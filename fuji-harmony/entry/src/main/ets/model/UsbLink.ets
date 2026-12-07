/**
 * USB 传输层（鸿蒙 usbManager）
 *
 * 对应网页版的 WebUSB 部分。与 WebUSB 的几处关键差异：
 * - claimInterface 返回 number（0 成功），不是 Promise
 * - 必须额外调 setInterface，否则 bulkTransfer 一律返回 -1
 * - bulkTransfer 自带 timeout 参数，不用自己用 Promise.race 包
 */
import { usbManager } from '@kit.BasicServicesKit';
import { FUJI_VID, READ_CHUNK, packContainer, unpackContainer, respName,
         ContainerType } from './Ptp';
import { PtpContainer, PtpResult } from './Types';

const USB_CLASS_STILL_IMAGE: number = 6;
const EP_TYPE_BULK: number = 2;
const EP_DIR_IN: number = 1;
const EP_DIR_OUT: number = 0;

export class UsbLink {
  private pipe: usbManager.USBDevicePipe | null = null;
  private iface: usbManager.USBInterface | null = null;
  private epIn: usbManager.USBEndpoint | null = null;
  private epOut: usbManager.USBEndpoint | null = null;
  private tid: number = 0;
  private log: (msg: string) => void;

  constructor(log: (msg: string) => void) {
    this.log = log;
  }

  isConnected(): boolean {
    return this.pipe !== null;
  }

  /** 枚举并连接富士相机，返回产品名 */
  async connect(): Promise<string> {
    const devices = usbManager.getDevices();
    this.log(`系统报告 ${devices.length} 个 USB 设备`);

    let target: usbManager.USBDevice | null = null;
    for (let i = 0; i < devices.length; i++) {
      const d = devices[i];
      this.log(`  设备 ${i}: ${d.manufacturerName} ${d.productName} ` +
               `VID=0x${d.vendorId.toString(16)} PID=0x${d.productId.toString(16)}`);
      if (d.vendorId === FUJI_VID) {
        target = d;
      }
    }
    if (target === null) {
      throw new Error('没有找到富士相机。检查：① 数据线能传数据（不是纯充电线）；' +
        '② 相机连接模式为 USB CARD READER；③ 改完模式要拔插一次才生效。');
    }

    const granted = await usbManager.requestRight(target.name);
    if (!granted) {
      throw new Error('USB 访问权限被拒绝');
    }
    this.log('已获得 USB 访问权限');

    this.pipe = usbManager.connectDevice(target);
    this.log('设备管道已建立');

    this.pickInterface(target);
    this.pickEndpoints();

    // ArkTS 不对属性访问做 null 收窄，必须先取到局部变量
    const pipe = this.pipe;
    const iface = this.iface;
    if (pipe === null || iface === null) {
      throw new Error('设备管道或接口未就绪');
    }

    // claimInterface 必须返回 0，且必须再调 setInterface
    const claimRet = usbManager.claimInterface(pipe, iface, true);
    if (claimRet !== 0) {
      throw new Error(`claimInterface 失败（返回 ${claimRet}）。可能被其他应用占用，` +
        '关闭相机相关 App 后拔插重试。');
    }
    this.log('claimInterface 成功');

    const setRet = usbManager.setInterface(pipe, iface);
    if (setRet !== 0) {
      this.log(`setInterface 返回 ${setRet}，继续尝试传输`);
    } else {
      this.log('setInterface 成功');
    }

    this.log(`接口 ${iface.id} 已就绪`);
    return target.productName;
  }

  /** 优先找 class=6（Still Image），否则退回第一个有 bulk 端点对的接口 */
  private pickInterface(dev: usbManager.USBDevice): void {
    const configs = dev.configs;
    let found: usbManager.USBInterface | null = null;

    for (let ci = 0; ci < configs.length && found === null; ci++) {
      const list = configs[ci].interfaces;
      for (let ii = 0; ii < list.length; ii++) {
        if (list[ii].clazz === USB_CLASS_STILL_IMAGE) {
          found = list[ii];
          this.log(`找到 PTP 接口 ${list[ii].id}（class 6）`);
          break;
        }
      }
    }

    if (found === null) {
      for (let ci = 0; ci < configs.length && found === null; ci++) {
        const list = configs[ci].interfaces;
        for (let ii = 0; ii < list.length; ii++) {
          const eps = list[ii].endpoints;
          let hasIn = false;
          let hasOut = false;
          for (let ei = 0; ei < eps.length; ei++) {
            if (this.isBulk(eps[ei])) {
              if (this.isIn(eps[ei])) hasIn = true;
              else hasOut = true;
            }
          }
          if (hasIn && hasOut) {
            found = list[ii];
            this.log(`没有 class=6 接口，退回接口 ${list[ii].id}`);
            break;
          }
        }
      }
    }

    if (found === null) {
      throw new Error('设备上没有可用的 PTP 接口，相机可能停在充电模式');
    }
    this.iface = found;
  }

  /**
   * 判断是否 bulk 端点。
   * 优先用 type 字段（鸿蒙解析后的枚举，理论值 2），
   * 同时兼容 attributes 低 2 位（USB 规范的 bmAttributes，bulk = 2）。
   */
  private isBulk(ep: usbManager.USBEndpoint): boolean {
    if (ep.type === EP_TYPE_BULK) return true;
    return (ep.attributes & 0x03) === 0x02;
  }

  /**
   * 判断是否 IN 端点。
   * 优先用 direction（理论值 1），同时兼容地址最高位（bEndpointAddress bit7）。
   */
  private isIn(ep: usbManager.USBEndpoint): boolean {
    if (ep.direction === EP_DIR_IN) return true;
    return (ep.address & 0x80) !== 0;
  }

  private pickEndpoints(): void {
    if (this.iface === null) throw new Error('接口未选择');
    const eps = this.iface.endpoints;
    this.log(`接口 ${this.iface.id} 共 ${eps.length} 个端点`);
    for (let i = 0; i < eps.length; i++) {
      const ep = eps[i];
      const bulk = this.isBulk(ep);
      const inDir = this.isIn(ep);
      this.log(`  端点 0x${ep.address.toString(16)} type=${ep.type} dir=${ep.direction} ` +
               `attr=0x${ep.attributes.toString(16)} maxPkt=${ep.maxPacketSize} ` +
               `→ ${bulk ? 'bulk' : '非bulk'}/${inDir ? 'IN' : 'OUT'}`);
      if (!bulk) continue;
      if (inDir) this.epIn = ep;
      else this.epOut = ep;
    }
    if (this.epIn === null || this.epOut === null) {
      throw new Error(`接口上没有 bulk 端点对（共 ${eps.length} 个端点，` +
        '详情见诊断日志）。如果端点全是 interrupt 类型，说明相机不在正确的 USB 模式。');
    }
    this.log(`端点：OUT=0x${this.epOut.address.toString(16)} ` +
             `IN=0x${this.epIn.address.toString(16)}`);
  }

  /** 断开并释放资源 */
  disconnect(): void {
    const pipe = this.pipe;
    const iface = this.iface;
    if (pipe === null) return;
    try {
      if (iface !== null) {
        usbManager.releaseInterface(pipe, iface);
      }
    } catch (e) {
      this.log('releaseInterface 异常：' + JSON.stringify(e));
    }
    try {
      usbManager.closePipe(pipe);
    } catch (e) {
      this.log('closePipe 异常：' + JSON.stringify(e));
    }
    this.pipe = null;
    this.iface = null;
    this.epIn = null;
    this.epOut = null;
    this.log('USB 已断开');
  }

  private async write(bytes: Uint8Array): Promise<void> {
    const pipe = this.pipe;
    const ep = this.epOut;
    if (pipe === null || ep === null) throw new Error('USB 未连接');
    const ret = await usbManager.bulkTransfer(pipe, ep, bytes, 5000);
    if (ret < 0) {
      throw new Error(`USB 写入失败（返回 ${ret}），可能是接口没有正确 setInterface`);
    }
  }

  private async read(length: number, timeout: number): Promise<Uint8Array> {
    const pipe = this.pipe;
    const ep = this.epIn;
    if (pipe === null || ep === null) throw new Error('USB 未连接');
    const buf = new Uint8Array(length);
    const ret = await usbManager.bulkTransfer(pipe, ep, buf, timeout);
    if (ret < 0) {
      throw new Error(`USB 读取失败（返回 ${ret}）`);
    }
    if (ret === 0) return new Uint8Array(0);
    return buf.slice(0, ret);
  }

  /** 读完一个完整容器：先看头部声明的长度，不够就继续读 */
  private async readContainer(timeout: number): Promise<PtpContainer> {
    let buf: Uint8Array = new Uint8Array(0);

    for (let guard = 0; guard < 64; guard++) {
      const chunk = await this.read(READ_CHUNK, timeout);
      if (chunk.length === 0) continue;   // 零长度包，跳过

      if (buf.length === 0) {
        buf = chunk;
      } else {
        const merged = new Uint8Array(buf.length + chunk.length);
        merged.set(buf, 0);
        merged.set(chunk, buf.length);
        buf = merged;
      }

      if (buf.length >= 4) {
        const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
        const total = view.getUint32(0, true);
        if (total > 0 && buf.length >= total) {
          return unpackContainer(buf);
        }
      }
    }
    throw new Error('容器读取失败：没凑够头部声明的长度');
  }

  /** 发一条命令并读回响应，中途插入的事件容器会被跳过 */
  /**
   * 带数据阶段的命令：Command → Data → Response。
   * 写设备属性（SetDevicePropValue）走这条路径。
   */
  async sendDataCommand(opcode: number, params: number[], payload: Uint8Array,
                        timeout: number): Promise<PtpResult> {
    if (this.pipe === null) throw new Error('USB 未连接');

    const tid = ++this.tid;
    this.log(`→ op 0x${opcode.toString(16)} tid=${tid} p=[${params.join(',')}] ` +
             `发出 ${payload.length} B`);

    await this.write(packContainer(ContainerType.Command, opcode, tid, params, new Uint8Array(0)));
    await this.write(packContainer(ContainerType.Data, opcode, tid, [], payload));

    let data: Uint8Array = new Uint8Array(0);
    for (let guard = 0; guard < 8; guard++) {
      const resp = await this.readContainer(timeout);
      if (resp.type === ContainerType.Event) {
        this.log(`  ← 事件 0x${resp.code.toString(16)}，跳过`);
        continue;
      }
      if (resp.type === ContainerType.Data) {
        data = resp.data;
        this.log(`  ← 数据 ${data.length} B`);
        continue;
      }
      if (resp.type === ContainerType.Response) {
        this.log(`  ← resp 0x${resp.code.toString(16)} ${respName(resp.code)}`);
        const result: PtpResult = { code: resp.code, params: resp.params, data: data };
        return result;
      }
    }
    throw new Error('响应解析异常：连续收到非预期容器');
  }

  async command(opcode: number, params: number[], timeout: number): Promise<PtpResult> {
    if (this.pipe === null) throw new Error('USB 未连接');

    const tid = ++this.tid;
    this.log(`→ op 0x${opcode.toString(16)} tid=${tid} p=[${params.join(',')}]`);
    await this.write(packContainer(ContainerType.Command, opcode, tid, params, new Uint8Array(0)));

    let data: Uint8Array = new Uint8Array(0);

    for (let guard = 0; guard < 8; guard++) {
      const resp = await this.readContainer(timeout);

      if (resp.type === ContainerType.Event) {
        this.log(`  ← 事件 0x${resp.code.toString(16)}，跳过`);
        continue;
      }
      if (resp.type === ContainerType.Data) {
        data = resp.data;
        this.log(`  ← 数据 ${data.length} B`);
        continue;
      }
      if (resp.type === ContainerType.Response) {
        this.log(`  ← resp 0x${resp.code.toString(16)} ${respName(resp.code)} data=${data.length} B`);
        const result: PtpResult = {
          code: resp.code,
          params: resp.params,
          data: data
        };
        return result;
      }
    }
    throw new Error('响应解析异常：连续收到非预期容器');
  }

  /** 重置事务号，OpenSession 要求是会话首个事务 */
  resetTransaction(): void {
    this.tid = 0;
  }
}
