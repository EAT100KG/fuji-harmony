/**
 * 富士自定义设置（C1–C7）的字段定义与显示映射。
 *
 * 属性 ID 与编码来自 filmkit（MIT）实测的 X-Processor 5 属性表。
 * 色调类属性以 ×10 的有符号整数存放，效果类属性多为 0/1/2 或合并枚举。
 */
import { RawProp, RecipeRow } from './Types';
import { asI16 } from './Ptp';

/** 配方相关属性 ID */
export class PropId {
  static readonly Slot: number = 0xD18C;
  static readonly Name: number = 0xD18D;
  static readonly ImageSize: number = 0xD18E;
  static readonly ImageQuality: number = 0xD18F;
  static readonly DynamicRange: number = 0xD190;
  static readonly FilmSim: number = 0xD192;
  static readonly MonoWC: number = 0xD193;
  static readonly MonoMG: number = 0xD194;
  static readonly Grain: number = 0xD195;
  static readonly ColorChrome: number = 0xD196;
  static readonly ColorChromeBlue: number = 0xD197;
  static readonly SmoothSkin: number = 0xD198;
  static readonly WB: number = 0xD199;
  static readonly WBShiftR: number = 0xD19A;
  static readonly WBShiftB: number = 0xD19B;
  static readonly ColorTemp: number = 0xD19C;
  static readonly Highlight: number = 0xD19D;
  static readonly Shadow: number = 0xD19E;
  static readonly Color: number = 0xD19F;
  static readonly Sharpness: number = 0xD1A0;
  static readonly HighIsoNR: number = 0xD1A1;
  static readonly Clarity: number = 0xD1A2;
  static readonly LongExpNR: number = 0xD1A3;
  static readonly ColorSpace: number = 0xD1A4;
}

/** 需要读取的属性范围（含端点） */
export const PROP_FIRST: number = 0xD18E;
export const PROP_LAST: number = 0xD1A5;

/** 胶片模拟 */
export function filmSimName(v: number): string {
  switch (v) {
    case 0x01: return 'PROVIA / 标准';
    case 0x02: return 'Velvia / 鲜艳';
    case 0x03: return 'ASTIA / 柔和';
    case 0x04: return 'PRO Neg. Hi';
    case 0x05: return 'PRO Neg. Std';
    case 0x06: return '黑白';
    case 0x07: return '黑白 + Ye';
    case 0x08: return '黑白 + R';
    case 0x09: return '黑白 + G';
    case 0x0A: return '棕褐';
    case 0x0B: return 'Classic Chrome';
    case 0x0C: return 'ACROS';
    case 0x0D: return 'ACROS + Ye';
    case 0x0E: return 'ACROS + R';
    case 0x0F: return 'ACROS + G';
    case 0x10: return 'ETERNA / 影院';
    case 0x11: return 'Classic Neg.';
    case 0x12: return 'ETERNA Bleach';
    case 0x13: return 'Nostalgic Neg.';
    case 0x14: return 'Reala Ace';
    default: return `未知 (${v})`;
  }
}

/** 是否黑白类模拟（这类没有「色彩」参数，但有黑白调色） */
export function isMono(v: number): boolean {
  return (v >= 0x06 && v <= 0x0A) || (v >= 0x0C && v <= 0x0F);
}

export function wbName(v: number): string {
  switch (v) {
    case 0x0000: return '原始';
    case 0x0002: return '自动';
    case 0x0004: return '日光';
    case 0x0006: return '白炽灯';
    case 0x0008: return '水下';
    case 0x8001: return '荧光灯 1';
    case 0x8002: return '荧光灯 2';
    case 0x8003: return '荧光灯 3';
    case 0x8006: return '阴天';
    case 0x8007: return '色温';
    case 0x8021: return '氛围优先';
    default: return `0x${v.toString(16)}`;
  }
}

function grainName(v: number): string {
  // 配方属性用 1..5 的扁平枚举（不是 UI 那种强弱/大小的合并编码）
  switch (v) {
    case 1: return '关';
    case 2: return '弱 · 小';
    case 3: return '强 · 小';
    case 4: return '弱 · 大';
    case 5: return '强 · 大';
    default: return `0x${v.toString(16)}`;
  }
}

function effectName(v: number): string {
  // 1=关 2=弱 3=强
  if (v === 1) return '关';
  if (v === 2) return '弱';
  if (v === 3) return '强';
  return `${v}`;
}

/** ×10 有符号值 → "+1.5" / "-2" / "0" */
function toneText(v: number): string {
  if (v === 0x8000) return '默认';
  const n = asI16(v) / 10;
  if (n === 0) return '0';
  const s = n > 0 ? `+${n}` : `${n}`;
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

function signedText(v: number): string {
  const n = asI16(v);
  return n > 0 ? `+${n}` : `${n}`;
}

/** 属性 ID → 参数名 */
export function labelOf(id: number): string {
  switch (id) {
    case PropId.ImageQuality: return '图像质量';
    case PropId.DynamicRange: return '动态范围';
    case PropId.FilmSim: return '胶片模拟';
    case PropId.MonoWC: return '黑白调色 WC';
    case PropId.MonoMG: return '黑白调色 MG';
    case PropId.Grain: return '颗粒效果';
    case PropId.ColorChrome: return '彩色铬效果';
    case PropId.ColorChromeBlue: return '彩色铬效果蓝';
    case PropId.SmoothSkin: return '平滑肌肤';
    case PropId.WB: return '白平衡';
    case PropId.WBShiftR: return '白平衡偏移 R';
    case PropId.WBShiftB: return '白平衡偏移 B';
    case PropId.ColorTemp: return '色温';
    case PropId.Highlight: return '高光';
    case PropId.Shadow: return '阴影';
    case PropId.Color: return '色彩';
    case PropId.Sharpness: return '锐度';
    case PropId.HighIsoNR: return '高 ISO 降噪';
    case PropId.Clarity: return '清晰度';
    case PropId.ColorSpace: return '色彩空间';
    default: return `0x${id.toString(16).toUpperCase()}`;
  }
}

/** 属性值 → 显示文本 */
function valueOf(id: number, v: number): string {
  switch (id) {
    case PropId.FilmSim: return filmSimName(v);
    case PropId.WB: return wbName(v);
    case PropId.DynamicRange: return `DR ${v}%`;
    case PropId.Grain: return grainName(v);
    case PropId.ColorChrome:
    case PropId.ColorChromeBlue:
    case PropId.SmoothSkin: return effectName(v);
    case PropId.WBShiftR:
    case PropId.WBShiftB: return signedText(v);
    case PropId.ColorTemp: return v > 0 ? `${v} K` : '—';
    case PropId.Highlight:
    case PropId.Shadow:
    case PropId.Color:
    case PropId.Sharpness:
    case PropId.Clarity:
    case PropId.MonoWC:
    case PropId.MonoMG: return toneText(v);
    case PropId.ColorSpace: return v === 1 ? 'sRGB' : (v === 2 ? 'Adobe RGB' : `${v}`);
    case PropId.ImageQuality: return `${v}`;
    case PropId.HighIsoNR: return v === 0x8000 ? '默认' : `${v}`;
    default: return `${v}`;
  }
}

/** 展示顺序：相机菜单的逻辑顺序 */
const ORDER: number[] = [
  PropId.FilmSim,
  PropId.DynamicRange,
  PropId.Highlight,
  PropId.Shadow,
  PropId.Color,
  PropId.Sharpness,
  PropId.Clarity,
  PropId.HighIsoNR,
  PropId.Grain,
  PropId.ColorChrome,
  PropId.ColorChromeBlue,
  PropId.SmoothSkin,
  PropId.MonoWC,
  PropId.MonoMG,
  PropId.WB,
  PropId.WBShiftR,
  PropId.WBShiftB,
  PropId.ColorTemp,
  PropId.ImageQuality,
  PropId.ColorSpace
];

/** 把原始属性整理成界面行 */
export function buildRows(props: RawProp[]): RecipeRow[] {
  const map: Map<number, number> = new Map<number, number>();
  for (let i = 0; i < props.length; i++) {
    map.set(props[i].id, props[i].value);
  }

  const filmSim = map.get(PropId.FilmSim);
  const mono = filmSim !== undefined && isMono(filmSim);
  const wb = map.get(PropId.WB);

  const rows: RecipeRow[] = [];
  for (let i = 0; i < ORDER.length; i++) {
    const id = ORDER[i];
    const v = map.get(id);
    if (v === undefined) continue;
    // 黑白调色只在黑白模拟下有效
    if ((id === PropId.MonoWC || id === PropId.MonoMG) && !mono) continue;
    // 色彩在黑白模拟下没有意义
    if (id === PropId.Color && mono) continue;
    // 色温只在白平衡=色温时显示
    if (id === PropId.ColorTemp && wb !== 0x8007) continue;
    // 偏移只在非自动白平衡下有意义，但自动也允许偏移，保留
    rows.push({ label: labelOf(id), value: valueOf(id, v) });
  }
  return rows;
}

/**
 * 相机要求的写入顺序。
 * 不是简单升序：白平衡 0xD199 之后必须紧跟色温 0xD19C，再写 R/B 偏移。
 */
const WRITE_ORDER: number[] = [
  0xD18E, 0xD18F, 0xD190, 0xD191, 0xD192, 0xD193, 0xD194,
  0xD195, 0xD196, 0xD197, 0xD198, 0xD199, 0xD19C, 0xD19A,
  0xD19B, 0xD19D, 0xD19E, 0xD19F, 0xD1A0, 0xD1A1, 0xD1A2,
  0xD1A3, 0xD1A4, 0xD1A5
];

function orderOf(id: number): number {
  for (let i = 0; i < WRITE_ORDER.length; i++) {
    if (WRITE_ORDER[i] === id) return i;
  }
  return 999;
}

/** 按相机要求的顺序排列待写属性 */
export function sortForWrite(props: RawProp[]): RawProp[] {
  const out = props.slice();
  out.sort((a: RawProp, b: RawProp): number => orderOf(a.id) - orderOf(b.id));
  return out;
}

/**
 * 写动态范围前先确保 D-Range 优先是关闭的。
 * 该选项开着的时候相机不接受单独设置 DR，会直接拒绝写入。
 */
export function ensureDRPriorityOff(props: RawProp[]): RawProp[] {
  for (let i = 0; i < props.length; i++) {
    if (props[i].id === 0xD191) return props;
  }
  const out = props.slice();
  const o: RawProp = { id: 0xD191, value: 0, text: '' };
  out.push(o);
  return out;
}
