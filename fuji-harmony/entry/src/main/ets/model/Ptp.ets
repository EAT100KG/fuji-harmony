/**
 * PTP / USB 协议层
 * 对应网页版的「二进制读写 + 容器打包」部分，逻辑完全一致。
 */
import { PtpContainer, FormatDesc, FileKind } from './Types';

/** 富士的 USB 厂商 ID */
export const FUJI_VID: number = 0x04CB;

/** 单次 bulk IN 请求长度。相机返回的是短包，这里给个够用的上限。 */
export const READ_CHUNK: number = 64 * 1024;

/** PTP 容器类型 */
export class ContainerType {
  static readonly Command: number = 0x0001;
  static readonly Data: number = 0x0002;
  static readonly Response: number = 0x0003;
  static readonly Event: number = 0x0004;
}

/** PTP 操作码 */
export class PtpOp {
  static readonly GetDeviceInfo: number = 0x1001;
  static readonly OpenSession: number = 0x1002;
  static readonly CloseSession: number = 0x1003;
  static readonly GetStorageIDs: number = 0x1004;
  static readonly GetStorageInfo: number = 0x1005;
  static readonly GetObjectHandles: number = 0x1007;
  static readonly GetObjectInfo: number = 0x1008;
  static readonly GetObject: number = 0x1009;
  static readonly GetThumb: number = 0x100A;
  static readonly GetPartialObject: number = 0x101B;
  static readonly GetDevicePropDesc: number = 0x1014;
  static readonly GetDevicePropValue: number = 0x1015;
  static readonly SetDevicePropValue: number = 0x1016;
}

/** 响应码 → 名称 */
export function respName(code: number): string {
  switch (code) {
    case 0x2001: return 'OK';
    case 0x2002: return 'GeneralError';
    case 0x2003: return 'SessionNotOpen';
    case 0x2004: return 'InvalidTransactionID';
    case 0x2005: return 'OperationNotSupported';
    case 0x2006: return 'ParameterNotSupported';
    case 0x2007: return 'IncompleteTransfer';
    case 0x2008: return 'InvalidStorageID';
    case 0x2009: return 'InvalidObjectHandle';
    case 0x200A: return 'DevicePropNotSupported';
    case 0x2019: return 'DeviceBusy';
    case 0x201E: return 'SessionAlreadyOpen';
    default: return '0x' + code.toString(16);
  }
}

/** 对象格式码 → 显示名与分类 */
export function formatOf(code: number): FormatDesc {
  switch (code) {
    case 0x3000: return { label: '其他', kind: FileKind.Other };
    case 0x3001: return { label: '文件夹', kind: FileKind.Other };
    case 0x3009: return { label: 'MP3', kind: FileKind.Other };
    case 0x300D: return { label: 'MOV', kind: FileKind.Video };
    case 0x300A: return { label: 'AVI', kind: FileKind.Video };
    case 0x300B: return { label: 'MPEG', kind: FileKind.Video };
    case 0x300C: return { label: 'ASF', kind: FileKind.Video };
    case 0x3801: return { label: 'JPEG', kind: FileKind.Image };
    case 0x3802: return { label: 'TIFF', kind: FileKind.Image };
    case 0x380B: return { label: 'PNG', kind: FileKind.Image };
    case 0x380C: return { label: 'TIFF', kind: FileKind.Image };
    // HEIF 系列：不同厂商用的码不完全一致，几个常见值都认一下
    case 0x380D: return { label: 'HEIF', kind: FileKind.Image };
    case 0x3810: return { label: 'HEIF', kind: FileKind.Image };
    case 0x3811: return { label: 'HEIF', kind: FileKind.Image };
    default:
      // 富士 RAW 走 vendor 段 0xB1xx
      if (code >= 0xB100 && code <= 0xB1FF) {
        return { label: 'RAF', kind: FileKind.Raw };
      }
      return { label: '0x' + code.toString(16).toUpperCase(), kind: FileKind.Other };
  }
}

/**
 * 打包一个 PTP 容器。
 * 布局：[0-3] 总长 [4-5] 类型 [6-7] 操作码 [8-11] 事务号 [12+] 参数
 */
export function packContainer(type: number, code: number, tid: number,
                              params: number[], data: Uint8Array): Uint8Array {
  const n = Math.min(params.length, 5);
  const total = 12 + n * 4 + data.length;
  const out = new Uint8Array(total);
  const view = new DataView(out.buffer);
  view.setUint32(0, total, true);
  view.setUint16(4, type, true);
  view.setUint16(6, code, true);
  view.setUint32(8, tid, true);

  let off = 12;
  for (let i = 0; i < n; i++) {
    view.setUint32(off, params[i], true);
    off += 4;
  }
  if (data.length > 0) {
    out.set(data, off);
  }
  return out;
}

/** 解析一个 PTP 容器 */
export function unpackContainer(raw: Uint8Array): PtpContainer {
  if (raw.length < 12) {
    throw new Error('容器长度不足：' + raw.length + ' 字节');
  }
  const view = new DataView(raw.buffer, raw.byteOffset, raw.byteLength);
  const type = view.getUint16(4, true);
  const code = view.getUint16(6, true);
  const tid = view.getUint32(8, true);

  const params: number[] = [];
  let data: Uint8Array = new Uint8Array(0);

  if (type === ContainerType.Data) {
    // DATA 阶段：头部之后全是负载
    data = raw.slice(12);
  } else if (type === ContainerType.Response) {
    // RESPONSE 阶段：头部之后是最多 5 个 uint32 参数
    const rest = raw.length - 12;
    const count = Math.min(Math.floor(rest / 4), 5);
    for (let i = 0; i < count; i++) {
      params.push(view.getUint32(12 + i * 4, true));
    }
  }

  const result: PtpContainer = {
    type: type,
    code: code,
    transactionId: tid,
    params: params,
    data: data
  };
  return result;
}

/** 小端游标读取器，用于解析 PTP 数据集 */
export class PtpReader {
  private view: DataView;
  private pos: number = 0;

  constructor(bytes: Uint8Array) {
    this.view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  }

  remaining(): number {
    return this.view.byteLength - this.pos;
  }

  u8(): number {
    const v = this.view.getUint8(this.pos);
    this.pos += 1;
    return v;
  }

  u16(): number {
    const v = this.view.getUint16(this.pos, true);
    this.pos += 2;
    return v;
  }

  u32(): number {
    const v = this.view.getUint32(this.pos, true);
    this.pos += 4;
    return v;
  }

  /** 容量字段是 UINT64，用 Number 承载（相机容量远小于 2^53） */
  u64(): number {
    const lo = this.view.getUint32(this.pos, true);
    const hi = this.view.getUint32(this.pos + 4, true);
    this.pos += 8;
    return hi * 0x100000000 + lo;
  }

  /** PTP 字符串：1 字节字符数（含结尾 null），随后 UCS-2LE */
  str(): string {
    if (this.remaining() < 1) return '';
    const n = this.u8();
    if (n === 0) return '';
    let s = '';
    for (let i = 0; i < n && this.remaining() >= 2; i++) {
      const c = this.u16();
      if (c !== 0) s += String.fromCharCode(c);
    }
    return s;
  }

  u16array(): number[] {
    const n = this.u32();
    const a: number[] = [];
    for (let i = 0; i < n; i++) a.push(this.u16());
    return a;
  }

  u32array(): number[] {
    const n = this.u32();
    const a: number[] = [];
    for (let i = 0; i < n; i++) a.push(this.u32());
    return a;
  }
}

/** 打包 UINT16 属性值（小端） */
export function packU16(v: number): Uint8Array {
  const b = new Uint8Array(2);
  new DataView(b.buffer).setUint16(0, v & 0xFFFF, true);
  return b;
}

/** 把 UINT16 按有符号解释（富士的色调类属性是有符号的） */
export function asI16(v: number): number {
  const u = v & 0xFFFF;
  return u >= 0x8000 ? u - 0x10000 : u;
}

/** 打包 PTP 字符串：1 字节字符数（含结尾 null）+ UCS-2LE */
export function packPtpString(s: string): Uint8Array {
  const n = s.length;
  const total = 1 + (n + 1) * 2;
  const out = new Uint8Array(total);
  out[0] = n + 1;
  const view = new DataView(out.buffer);
  for (let i = 0; i < n; i++) {
    view.setUint16(1 + i * 2, s.charCodeAt(i), true);
  }
  view.setUint16(1 + n * 2, 0, true);
  return out;
}

/**
 * 按扩展名兜底判断类别。
 * 相机上报的对象格式码不一定覆盖 HEIF 这类新格式（富士存成 .HIF），
 * 归不到图片就会被当成「其他」，缩略图那一步直接跳过。
 */
export function kindByExt(filename: string): string {
  const n = filename.toLowerCase();
  const dot = n.lastIndexOf('.');
  if (dot < 0) return '';
  const ext = n.substring(dot + 1);
  if (ext === 'jpg' || ext === 'jpeg' || ext === 'heif' || ext === 'heic' ||
      ext === 'hif' || ext === 'tif' || ext === 'tiff' || ext === 'png') {
    return FileKind.Image;
  }
  if (ext === 'raf' || ext === 'dng') return FileKind.Raw;
  if (ext === 'mov' || ext === 'mp4' || ext === 'avi') return FileKind.Video;
  return '';
}

/** 按扩展名给出显示名 */
export function labelByExt(filename: string): string {
  const n = filename.toLowerCase();
  const dot = n.lastIndexOf('.');
  if (dot < 0) return '';
  const ext = n.substring(dot + 1);
  if (ext === 'jpg' || ext === 'jpeg') return 'JPEG';
  if (ext === 'heif' || ext === 'heic' || ext === 'hif') return 'HEIF';
  if (ext === 'tif' || ext === 'tiff') return 'TIFF';
  if (ext === 'png') return 'PNG';
  if (ext === 'raf') return 'RAF';
  if (ext === 'mov' || ext === 'mp4') return 'MOV';
  return '';
}
