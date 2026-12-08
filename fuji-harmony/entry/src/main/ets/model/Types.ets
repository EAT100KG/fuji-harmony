/**
 * 共享类型定义
 * ArkTS 要求所有对象字面量都有明确的类型上下文，因此统一放在这里。
 */
import { image } from '@kit.ImageKit';

/** PTP 容器 */
export interface PtpContainer {
  type: number;
  code: number;
  transactionId: number;
  params: number[];
  data: Uint8Array;
}

/** 一次 PTP 事务的结果 */
export interface PtpResult {
  code: number;
  params: number[];
  data: Uint8Array;
}

/** GetDeviceInfo 解析结果 */
export interface DeviceInfo {
  manufacturer: string;
  model: string;
  version: string;
  serial: string;
  operations: number[];
}

/** GetStorageInfo 解析结果 */
export interface StorageInfo {
  desc: string;
  maxCap: number;
  free: number;
  images: number;
}

/** GetObjectInfo 解析结果 */
export interface ObjectInfo {
  handle: number;
  storageID: number;
  format: number;
  size: number;
  thumbSize: number;
  width: number;
  height: number;
  parent: number;
  filename: string;
  captureDate: string;
}

/** 文件大类 */
export class FileKind {
  static readonly Image: string = 'image';
  static readonly Raw: string = 'raw';
  static readonly Video: string = 'video';
  static readonly Other: string = 'other';
}

/**
 * 网格里的一项。
 * 必须用 @Observed 类而不是 interface —— 否则 ForEach 复用旧组件，
 * 缩略图加载完成、选中状态变化都不会触发重绘（key 不变即视为同一项）。
 */
@Observed
export class PhotoItem {
  handle: number = 0;
  filename: string = '';
  size: number = 0;
  format: number = 0;
  kind: string = '';
  /** 显示用的格式名；格式码认不出时按扩展名兜底，空串表示按 format 现算 */
  label: string = '';
  width: number = 0;
  height: number = 0;
  date: string = '';
  /** 拍摄时间的毫秒值，用于日期筛选和排序；解析失败为 0 */
  captureMs: number = 0;
  selected: boolean = false;
  /** 缩略图解码后的位图，未加载时为 null */
  thumb: image.PixelMap | null = null;
}

/** 格式码 → 显示名 + 大类 */
export interface FormatDesc {
  label: string;
  kind: string;
}

/** 存储卡下拉项 */
export interface StorageOption {
  id: number;
  label: string;
}

/* ================= 配方 ================= */

/** 一个设备属性的原始值 */
export interface RawProp {
  id: number;
  /** UINT16 原值；字符串属性填 0 */
  value: number;
  text: string;
}

/** 相机上的一个自定义设置槽位（C1–C7） */
export interface RecipeSlot {
  slot: number;
  name: string;
  /** 是否成功读到属性 */
  ok: boolean;
  props: RawProp[];
}

/** 界面上一行「参数名 → 值」 */
export interface RecipeRow {
  label: string;
  value: string;
}

/** 写入配方的结果 */
export interface WriteResult {
  ok: boolean;
  error: string;
  /** 写被拒的属性名 */
  failed: string[];
  /** 写入成功但回读不一致的属性名 */
  mismatch: string[];
  writtenCount: number;
  /** 写入前该槽位的原始内容，用于还原 */
  backup: RawProp[];
  backupName: string;
}
