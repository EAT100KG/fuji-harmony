/**
 * 富士 PTP 会话层
 * 所有相机命令都走这里，经串行队列保证事务号不乱。
 */
import { UsbLink } from './UsbLink';
import { PtpOp, PtpReader, respName, packU16, packPtpString } from './Ptp';
import { PtpResult, DeviceInfo, StorageInfo, ObjectInfo, RawProp, RecipeSlot, WriteResult } from './Types';
import { PropId, PROP_FIRST, PROP_LAST, labelOf, sortForWrite, ensureDRPriorityOff } from './Recipe';

/** PTP 事务必须严格串行，否则事务号错乱、后续响应全部对不上 */
class SerialQueue {
  private tail: Promise<void> = Promise.resolve();

  run<T>(fn: () => Promise<T>): Promise<T> {
    const p: Promise<T> = this.tail.then(
      (): Promise<T> => fn(),
      (): Promise<T> => fn()
    );
    this.tail = p.then((): void => {}, (): void => {});
    return p;
  }
}

export class FujiSession {
  private link: UsbLink;
  private q: SerialQueue = new SerialQueue();
  private opened: boolean = false;
  private log: (msg: string) => void;

  model: string = '';
  operations: number[] = [];

  constructor(link: UsbLink, log: (msg: string) => void) {
    this.link = link;
    this.log = log;
  }

  isOpen(): boolean {
    return this.opened;
  }

  private call(opcode: number, params: number[], timeout: number): Promise<PtpResult> {
    return this.q.run((): Promise<PtpResult> => this.link.command(opcode, params, timeout));
  }

  /** 连接 + 开会话 + 读设备信息 */
  async connect(): Promise<string> {
    const name = await this.link.connect();

    this.log('开始 OpenSession（会话首个事务，tid=1）');
    await this.openSession();

    const info = await this.deviceInfo();
    this.model = info.model;
    this.operations = info.operations;
    this.log(`设备：${info.manufacturer} ${info.model} fw=${info.version}`);
    this.log(`相机报告支持 ${info.operations.length} 项操作`);

    const codes: number[] = [0x1004, 0x1007, 0x1008, 0x1009, 0x100A, 0x101B];
    const names: string[] = ['GetStorageIDs', 'GetObjectHandles', 'GetObjectInfo',
                             'GetObject', 'GetThumb', 'GetPartialObject'];
    for (let i = 0; i < codes.length; i++) {
      const has = this.operations.indexOf(codes[i]) >= 0;
      this.log(`  ${names[i]} (0x${codes[i].toString(16)}): ${has ? '支持' : '不支持'}`);
    }

    return name;
  }

  private async openSession(): Promise<void> {
    let code = await this.tryOpen(1);
    if (code === 0x2001) {
      this.opened = true;
      return;
    }

    if (code === 0x201E) {
      this.log('会话已存在，先 CloseSession 再重连');
      try {
        await this.call(PtpOp.CloseSession, [], 8000);
      } catch (err) {
        this.log('CloseSession 异常：' + JSON.stringify(err));
      }
      this.link.disconnect();
      await this.link.connect();
      code = await this.tryOpen(1);
      if (code === 0x2001) {
        this.opened = true;
        return;
      }
    }

    if (code === 0x2006) {
      this.log('SessionID=1 被拒，改用 0 重试');
      code = await this.tryOpen(0);
      if (code === 0x2001) {
        this.opened = true;
        return;
      }
    }

    throw new Error(`OpenSession 失败：${respName(code)} (0x${code.toString(16)})`);
  }

  /** OpenSession 必须是会话的第一个事务，每次尝试都把事务号归零 */
  private async tryOpen(sid: number): Promise<number> {
    this.link.resetTransaction();
    const r = await this.call(PtpOp.OpenSession, [sid], 10000);
    return r.code;
  }

  async deviceInfo(): Promise<DeviceInfo> {
    const r = await this.call(PtpOp.GetDeviceInfo, [], 10000);
    if (r.code !== 0x2001) {
      throw new Error('GetDeviceInfo 失败：' + respName(r.code));
    }
    const rd = new PtpReader(r.data);
    rd.u16();              // StandardVersion
    rd.u32();              // VendorExtensionID
    rd.u16();              // VendorExtensionVersion
    rd.str();              // VendorExtensionDesc
    rd.u16();              // FunctionalMode
    const ops = rd.u16array();      // OperationsSupported
    rd.u16array();                  // EventsSupported
    rd.u16array();                  // DevicePropertiesSupported
    rd.u16array();                  // CaptureFormats
    rd.u16array();                  // ImageFormats
    const manufacturer = rd.str();
    const model = rd.str();
    const version = rd.str();
    const serial = rd.str();

    const info: DeviceInfo = {
      manufacturer: manufacturer,
      model: model,
      version: version,
      serial: serial,
      operations: ops
    };
    return info;
  }

  /* ================= 连接模式识别 ================= */

  /**
   * 判断相机当前处于哪个 USB 模式。
   *
   * 实测依据（X-E5 固件 1.12）：
   * - USB CARD READER：25 项操作，支持 GetPartialObject(0x101B)
   * - USB RAW CONV./BACKUP RESTORE：20 项操作，不支持 0x101B
   *
   * 所以 0x101B 是可靠的判别位。配方模式再补一次属性探测做确认。
   */
  async detectMode(): Promise<string> {
    const canPartial = this.operations.indexOf(0x101B) >= 0;
    this.log(`模式判别：GetPartialObject ${canPartial ? '支持' : '不支持'}`);

    if (canPartial) {
      this.log('→ 判定为 USB CARD READER（传图）');
      return 'files';
    }

    // 确认属性通道真的可用，否则配方页没法工作
    const probe = await this.getPropU16(PropId.Slot);
    if (probe === null) {
      this.log('属性探测失败：读不到 0xD18C');
      throw new Error('相机处于配方模式，但读不到自定义设置属性。' +
        '请在相机菜单确认「连接模式」为 USB RAW CONV./BACKUP RESTORE，并拔线重插。');
    }
    this.log(`→ 判定为 RAW CONV.（配方），当前槽位 C${probe}`);
    return 'recipe';
  }

  /* ================= 设备属性 ================= */

  async getPropRaw(id: number): Promise<Uint8Array | null> {
    const r = await this.call(PtpOp.GetDevicePropValue, [id], 8000);
    if (r.code !== 0x2001) return null;
    return r.data;
  }

  async getPropU16(id: number): Promise<number | null> {
    const d = await this.getPropRaw(id);
    if (d === null || d.length < 2) return null;
    const view = new DataView(d.buffer, d.byteOffset, d.byteLength);
    return view.getUint16(0, true);
  }

  async getPropString(id: number): Promise<string | null> {
    const d = await this.getPropRaw(id);
    if (d === null || d.length === 0) return null;
    return new PtpReader(d).str();
  }

  async setPropRaw(id: number, payload: Uint8Array): Promise<boolean> {
    try {
      const r = await this.q.run(
        (): Promise<PtpResult> =>
          this.link.sendDataCommand(PtpOp.SetDevicePropValue, [id], payload, 8000)
      );
      return r.code === 0x2001;
    } catch (err) {
      this.log(`写属性 0x${id.toString(16)} 异常`);
      return false;
    }
  }

  async setPropU16(id: number, value: number): Promise<boolean> {
    return this.setPropRaw(id, packU16(value));
  }

  async setPropString(id: number, value: string): Promise<boolean> {
    return this.setPropRaw(id, packPtpString(value));
  }

  /* ================= 配方槽位 ================= */

  /** 读当前选中槽位的全部属性 */
  private async readSlotProps(): Promise<RawProp[]> {
    const props: RawProp[] = [];
    for (let id = PROP_FIRST; id <= PROP_LAST; id++) {
      const v = await this.getPropU16(id);
      if (v === null) continue;
      const p: RawProp = { id: id, value: v, text: '' };
      props.push(p);
    }
    return props;
  }

  /** 选中某个槽位并读出它的内容 */
  async readSlot(slot: number): Promise<RecipeSlot> {
    const switched = await this.setPropU16(PropId.Slot, slot);
    if (!switched) {
      const empty: RecipeSlot = { slot: slot, name: '', ok: false, props: [] };
      return empty;
    }
    const name = await this.getPropString(PropId.Name);
    const props = await this.readSlotProps();
    const item: RecipeSlot = {
      slot: slot,
      name: name === null ? '' : name,
      ok: props.length > 0,
      props: props
    };
    return item;
  }

  /**
   * 写入配方到指定槽位。
   *
   * 顺序：备份原内容 → 选槽 → 写名称 → 逐项写属性 → 回读校验。
   * 只写传进来的字段，没提到的参数保持相机原值，这样「只改色调曲线」
   * 这类局部配方也不会把别的设置冲掉。
   */
  async writeRecipe(slot: number, name: string, props: RawProp[]): Promise<WriteResult> {
    const res: WriteResult = {
      ok: false,
      error: '',
      failed: [],
      mismatch: [],
      writtenCount: 0,
      backup: [],
      backupName: ''
    };

    // 1. 选槽 + 备份
    if (!await this.setPropU16(PropId.Slot, slot)) {
      res.error = `无法切换到 C${slot}，相机可能不允许修改自定义设置`;
      return res;
    }
    const oldName = await this.getPropString(PropId.Name);
    res.backupName = oldName === null ? '' : oldName;
    res.backup = await this.readSlotProps();
    this.log(`C${slot} 已备份（${res.backup.length} 项，名称「${res.backupName}」）`);

    // 2. 名称
    if (name.length > 0) {
      const nameOk = await this.setPropString(PropId.Name, name);
      if (!nameOk) this.log(`名称写入被拒，保留原名`);
    }

    // 3. 按相机要求的顺序写；写 DR 时先关掉 D-Range 优先
    let toWrite = sortForWrite(props);
    let hasDR = false;
    for (let i = 0; i < toWrite.length; i++) {
      if (toWrite[i].id === PropId.DynamicRange) hasDR = true;
    }
    if (hasDR) toWrite = sortForWrite(ensureDRPriorityOff(toWrite));

    for (let i = 0; i < toWrite.length; i++) {
      const p = toWrite[i];
      const ok = await this.setPropU16(p.id, p.value);
      if (ok) res.writtenCount++;
      else res.failed.push(labelOf(p.id));
    }

    // 4. 回读校验
    for (let i = 0; i < toWrite.length; i++) {
      const p = toWrite[i];
      if (res.failed.indexOf(labelOf(p.id)) >= 0) continue;
      const rb = await this.getPropU16(p.id);
      if (rb === null) continue;
      if ((rb & 0xFFFF) !== (p.value & 0xFFFF)) {
        res.mismatch.push(`${labelOf(p.id)}（写 ${p.value} 读 ${rb}）`);
      }
    }

    res.ok = res.failed.length === 0 && res.mismatch.length === 0;
    if (!res.ok && res.error.length === 0) {
      res.error = res.failed.length > 0
        ? `有 ${res.failed.length} 项被相机拒绝`
        : `有 ${res.mismatch.length} 项回读不一致`;
      if (res.failed.indexOf('动态范围') >= 0) {
        res.error += '（DR400 要求 ISO ≥ 500，X-E5 原生 ISO 125，把 ISO 调高再试）';
      }
    }
    this.log(`C${slot} 写入完成：成功 ${res.writtenCount}/${toWrite.length}，` +
             `拒绝 ${res.failed.length}，不一致 ${res.mismatch.length}`);
    return res;
  }

  /** 把备份写回槽位 */
  async restoreSlot(slot: number, backup: RawProp[], name: string): Promise<boolean> {
    if (!await this.setPropU16(PropId.Slot, slot)) return false;
    if (name.length > 0) await this.setPropString(PropId.Name, name);
    let ok = true;
    for (let i = 0; i < backup.length; i++) {
      const r = await this.setPropU16(backup[i].id, backup[i].value);
      if (!r) ok = false;
    }
    this.log(`C${slot} 已还原${ok ? '' : '（部分失败）'}`);
    return ok;
  }

  /**
   * 扫描 C1–C7。
   * 选槽要写 0xD18C —— 这是唯一的切换方式，扫完必须还原成原来的槽位。
   */
  async scanSlots(onStep: (slot: number, total: number) => void): Promise<RecipeSlot[]> {
    const out: RecipeSlot[] = [];
    const TOTAL = 7;

    const cur = await this.getPropU16(PropId.Slot);
    const origSlot = cur === null ? 1 : cur;
    this.log(`当前槽位 C${origSlot}，开始扫描 C1–C${TOTAL}`);

    for (let slot = 1; slot <= TOTAL; slot++) {
      onStep(slot, TOTAL);
      const switched = await this.setPropU16(PropId.Slot, slot);
      if (!switched) {
        this.log(`C${slot}：选槽失败，跳过`);
        const empty: RecipeSlot = { slot: slot, name: '', ok: false, props: [] };
        out.push(empty);
        continue;
      }
      const name = await this.getPropString(PropId.Name);
      const props = await this.readSlotProps();
      const item: RecipeSlot = {
        slot: slot,
        name: name === null ? '' : name,
        ok: props.length > 0,
        props: props
      };
      out.push(item);
      this.log(`C${slot}：「${item.name}」读到 ${props.length} 项`);
    }

    await this.setPropU16(PropId.Slot, origSlot);
    this.log(`已还原槽位 C${origSlot}`);
    return out;
  }

  async storageIDs(): Promise<number[]> {
    const r = await this.call(PtpOp.GetStorageIDs, [], 10000);
    if (r.code !== 0x2001) {
      throw new Error('GetStorageIDs 失败：' + respName(r.code));
    }
    return new PtpReader(r.data).u32array();
  }

  async storageInfo(id: number): Promise<StorageInfo> {
    const r = await this.call(PtpOp.GetStorageInfo, [id], 10000);
    if (r.code !== 0x2001) {
      const empty: StorageInfo = { desc: '存储 ' + id, maxCap: 0, free: 0, images: 0 };
      return empty;
    }
    const rd = new PtpReader(r.data);
    rd.u16();              // StorageType
    rd.u16();              // FilesystemType
    rd.u16();              // AccessCapability
    const maxCap = rd.u64();
    const free = rd.u64();
    const images = rd.u32();
    const desc = rd.str();
    rd.str();              // VolumeLabel

    const info: StorageInfo = {
      desc: desc.length > 0 ? desc : ('存储 ' + id),
      maxCap: maxCap,
      free: free,
      images: images
    };
    return info;
  }

  async objectHandles(storage: number, format: number, parent: number): Promise<number[]> {
    const r = await this.call(PtpOp.GetObjectHandles, [storage, format, parent], 10000);
    if (r.code !== 0x2001) {
      throw new Error('GetObjectHandles 失败：' + respName(r.code));
    }
    return new PtpReader(r.data).u32array();
  }

  async objectInfo(handle: number): Promise<ObjectInfo | null> {
    const r = await this.call(PtpOp.GetObjectInfo, [handle], 10000);
    if (r.code !== 0x2001) return null;

    const rd = new PtpReader(r.data);
    const storageID = rd.u32();
    const format = rd.u16();
    rd.u16();              // ProtectionStatus
    const size = rd.u32();
    rd.u16();              // ThumbFormat
    // 注意：PTPObjectInfo 是 packed 结构，ThumbCompressedSize 在偏移 14 而不是 16
    const thumbSize = rd.u32();
    rd.u32();              // ThumbPixWidth
    rd.u32();              // ThumbPixHeight
    const w = rd.u32();
    const h = rd.u32();
    rd.u32();              // ImageBitDepth
    const parent = rd.u32();
    rd.u16();              // AssociationType
    rd.u32();              // AssociationDesc
    rd.u32();              // SequenceNumber
    const filename = rd.str();
    const captureDate = rd.str();
    rd.str();              // ModificationDate

    const info: ObjectInfo = {
      handle: handle,
      storageID: storageID,
      format: format,
      size: size,
      thumbSize: thumbSize,
      width: w,
      height: h,
      parent: parent,
      filename: filename,
      captureDate: captureDate
    };
    return info;
  }

  async thumb(handle: number): Promise<Uint8Array | null> {
    try {
      const r = await this.call(PtpOp.GetThumb, [handle], 15000);
      if (r.code !== 0x2001 || r.data.length === 0) return null;
      return r.data;
    } catch (err) {
      return null;
    }
  }

  async partialObject(handle: number, offset: number, maxBytes: number): Promise<Uint8Array> {
    const r = await this.call(PtpOp.GetPartialObject, [handle, offset, maxBytes], 30000);
    if (r.code !== 0x2001) {
      throw new Error('GetPartialObject 失败：' + respName(r.code));
    }
    return r.data;
  }

  async fullObject(handle: number): Promise<Uint8Array> {
    const r = await this.call(PtpOp.GetObject, [handle], 60000);
    if (r.code !== 0x2001) {
      throw new Error('GetObject 失败：' + respName(r.code));
    }
    return r.data;
  }

  /**
   * 递归遍历整个存储。
   * 不能指望 ParentObjectHandle=0xFFFFFFFF 让相机递归返回全部 ——
   * 富士只返回根目录的直接子项（通常就一个 DCIM 文件夹），必须手动 BFS。
   */
  async listAll(storage: number,
                onProgress: (files: number, folders: number) => void): Promise<ObjectInfo[]> {
    const files: ObjectInfo[] = [];
    const queue: number[] = [0];
    const visited: number[] = [];
    let folders = 0;

    while (queue.length > 0) {
      const parent = queue.shift();
      if (parent === undefined) break;
      if (visited.indexOf(parent) >= 0) continue;
      visited.push(parent);

      let handles: number[] = [];
      try {
        handles = await this.objectHandles(storage, 0, parent);
      } catch (err) {
        this.log(`列目录 0x${parent.toString(16)} 失败：` + JSON.stringify(err));
        continue;
      }
      this.log(`目录 0x${parent.toString(16)}: ${handles.length} 个对象`);

      for (let i = 0; i < handles.length; i++) {
        const info = await this.objectInfo(handles[i]);
        if (info === null || info.filename.length === 0) continue;
        if (info.format === 0x3001) {
          // Association = 文件夹，入队继续遍历
          folders++;
          queue.push(handles[i]);
        } else {
          files.push(info);
        }
        onProgress(files.length, folders);
      }
    }

    this.log(`遍历完成：${folders} 个文件夹，${files.length} 个文件`);
    return files;
  }

  async close(): Promise<void> {
    if (this.opened) {
      try {
        await this.call(PtpOp.CloseSession, [], 8000);
      } catch (err) {
        this.log('CloseSession 异常：' + JSON.stringify(err));
      }
      this.opened = false;
    }
    this.link.disconnect();
  }
}
