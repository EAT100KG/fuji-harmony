/**
 * 配方文案解析。
 *
 * 社交平台上的配方大多是「键：值」的纯文本，后面跟一段风格描述。
 * 这里只认冒号左边的已知键名，正文段落自动跳过。
 *
 * 支持的写法（中英文、全角半角混排都能认）：
 *   胶片模拟：ETERNA BLEACH BYPASS
 *   白平衡：5200K     R+1 B+1
 *   色调曲线：H-1.5   S-1
 *   动态范围：DR400
 *   色彩效果：关 / 彩色fx蓝色：弱 / 色彩：+1 / 锐度：0
 */
import { RawProp, RecipeRow } from './Types';
import { PropId, buildRows, sortForWrite, ensureDRPriorityOff } from './Recipe';

export interface RecipeDraft {
  name: string;
  props: RawProp[];
  rows: RecipeRow[];
  warnings: string[];
}

function pushProp(arr: RawProp[], id: number, value: number): void {
  const v = value < 0 ? value + 0x10000 : value;
  for (let i = 0; i < arr.length; i++) {
    if (arr[i].id === id) {
      arr[i].value = v;
      return;
    }
  }
  const o: RawProp = { id: id, value: v, text: '' };
  arr.push(o);
}

/** 归一化键名：去掉空白和装饰符 */
function normKey(k: string): string {
  return k.replace(/\s/g, '').replace(/[·•*]/g, '').toUpperCase();
}

/** 归一化值：去空白，便于包含匹配 */
function flat(v: string): string {
  return v.replace(/\s|\.|\(|\)|（|）/g, '').toUpperCase();
}

function filmSimFromText(v: string): number {
  const t = flat(v);
  if (t.length === 0) return -1;

  // 漂白必须排在 ETERNA 前面
  if (t.indexOf('BLEACH') >= 0 || t === 'EB' || t.indexOf('漂白') >= 0) return 0x12;
  if (t.indexOf('CLASSICNEG') >= 0 || t === 'CN' || t.indexOf('经典负片') >= 0) return 0x11;
  if (t.indexOf('CLASSICCHROME') >= 0 || t === 'CC' || t.indexOf('经典正片') >= 0) return 0x0B;
  if (t.indexOf('NOSTALGIC') >= 0 || t === 'NN' || t.indexOf('怀旧') >= 0) return 0x13;
  if (t.indexOf('REALA') >= 0 || t === 'RA') return 0x14;
  if (t.indexOf('ETERNA') >= 0 || t.indexOf('影院') >= 0) return 0x10;

  if (t.indexOf('ACROS') === 0) {
    const rest = t.substring(5);
    if (rest.indexOf('YE') >= 0 || rest.indexOf('黄') >= 0) return 0x0D;
    if (rest.indexOf('红') >= 0 || rest === '+R') return 0x0E;
    if (rest.indexOf('绿') >= 0 || rest === '+G') return 0x0F;
    return 0x0C;
  }

  if (t.indexOf('黑白') === 0 || t.indexOf('MONOCHROME') >= 0 || t === 'BW') {
    if (t.indexOf('黄') >= 0 || t.indexOf('YE') >= 0) return 0x07;
    if (t.indexOf('红') >= 0 || t.indexOf('+R') >= 0) return 0x08;
    if (t.indexOf('绿') >= 0 || t.indexOf('+G') >= 0) return 0x09;
    return 0x06;
  }

  if (t.indexOf('PROVIA') >= 0 || t.indexOf('标准') >= 0) return 0x01;
  if (t.indexOf('VELVIA') >= 0 || t.indexOf('鲜艳') >= 0) return 0x02;
  if (t.indexOf('ASTIA') >= 0 || t.indexOf('柔和') >= 0) return 0x03;
  if (t.indexOf('PRONEGHI') >= 0 || t.indexOf('NEGHI') >= 0) return 0x04;
  if (t.indexOf('PRONEGSTD') >= 0 || t.indexOf('NEGSTD') >= 0) return 0x05;
  if (t.indexOf('SEPIA') >= 0 || t.indexOf('棕褐') >= 0) return 0x0A;
  return -1;
}

function wbFromText(v: string): number {
  const t = flat(v);
  if (/\d{3,5}K/.test(t)) return 0x8007;
  if (t.indexOf('氛围') >= 0) return 0x8021;
  if (t.indexOf('自动') >= 0 || t.indexOf('AUTO') >= 0) return 0x0002;
  if (t.indexOf('日光') >= 0 || t.indexOf('DAYLIGHT') >= 0) return 0x0004;
  if (t.indexOf('阴天') >= 0 || t.indexOf('SHADE') >= 0) return 0x8006;
  if (t.indexOf('白炽') >= 0 || t.indexOf('INCANDESCENT') >= 0) return 0x0006;
  if (t.indexOf('水下') >= 0 || t.indexOf('UNDERWATER') >= 0) return 0x0008;
  if (t.indexOf('荧光') >= 0 || t.indexOf('FLUORESCENT') >= 0) {
    if (t.indexOf('3') >= 0) return 0x8003;
    if (t.indexOf('2') >= 0) return 0x8002;
    return 0x8001;
  }
  return -1;
}

/** 关 / 弱 / 强 → 0 / 1 / 2 */
function effectFromText(v: string): number {
  const t = flat(v);
  if (t.indexOf('关') >= 0 || t.indexOf('OFF') >= 0 || t === '0') return 0;
  if (t.indexOf('弱') >= 0 || t.indexOf('WEAK') >= 0 || t === '1') return 1;
  if (t.indexOf('强') >= 0 || t.indexOf('STRONG') >= 0 || t === '2') return 2;
  return -1;
}

/** 颗粒：0 / 弱小 0x0002 / 强小 0x0003 / 弱大 0x0102 / 强大 0x0103 */
/** 返回相机编码：1=关 2=弱小 3=强小 4=弱大 5=强大 */
function grainFromText(v: string): number {
  const t = flat(v);
  if (t.indexOf('关') >= 0 || t.indexOf('OFF') >= 0) return 1;
  const large = t.indexOf('大') >= 0 || t.indexOf('LARGE') >= 0;
  if (t.indexOf('弱') >= 0 || t.indexOf('WEAK') >= 0) return large ? 4 : 2;
  if (t.indexOf('强') >= 0 || t.indexOf('STRONG') >= 0) return large ? 5 : 3;
  return -1;
}

/** 抓带符号数字，如 "+1" "-1.5" */
function num(s: string): number {
  const m = /[+-]?\d+(?:\.\d+)?/.exec(s);
  if (m === null) return NaN;
  return Number.parseFloat(m[0]);
}

/** 降噪 UI 值 → 富士私有编码 */
function encodeNR(v: number): number {
  switch (Math.round(v)) {
    case -4: return 0x8000;
    case -3: return 0x7000;
    case -2: return 0x4000;
    case -1: return 0x3000;
    case 0: return 0x2000;
    case 1: return 0x1000;
    case 2: return 0x0000;
    case 3: return 0x6000;
    case 4: return 0x5000;
    default: return 0x2000;
  }
}

function shortName(filmSim: number): string {
  switch (filmSim) {
    case 0x01: return 'PROVIA';
    case 0x02: return 'VELVIA';
    case 0x03: return 'ASTIA';
    case 0x04: return 'NEG HI';
    case 0x05: return 'NEG STD';
    case 0x06: return 'B&W';
    case 0x0A: return 'SEPIA';
    case 0x0B: return 'CC';
    case 0x0C: return 'ACROS';
    case 0x10: return 'ETERNA';
    case 0x11: return 'CN';
    case 0x12: return 'EB';
    case 0x13: return 'NN';
    case 0x14: return 'RA';
    default: return 'RECIPE';
  }
}

export function parseRecipeText(text: string): RecipeDraft {
  const props: RawProp[] = [];
  const warnings: string[] = [];
  let name = '';
  let filmSim = -1;

  const raw = text.replace(/\r/g, '').replace(/：/g, ':').replace(/　/g, ' ');
  const lines = raw.split('\n');

  for (let i = 0; i < lines.length; i++) {
    let line = lines[i].trim();
    if (line.length === 0) continue;
    line = line.replace(/^[·•*\-]+/, '').trim();

    const colon = line.indexOf(':');
    if (colon <= 0 || colon > 14) continue;          // 没有键值结构 → 正文

    const key = normKey(line.substring(0, colon));
    const val = line.substring(colon + 1).trim();
    if (val.length === 0) continue;

    if (key === '名称' || key === '配方名' || key === 'NAME') {
      name = val;
      continue;
    }

    if (key.indexOf('胶片模拟') >= 0 || key.indexOf('菲林') >= 0 ||
        key === 'FILMSIMULATION' || key === '模拟') {
      const id = filmSimFromText(val);
      if (id > 0) {
        filmSim = id;
        pushProp(props, PropId.FilmSim, id);
      } else {
        warnings.push(`认不出胶片模拟：${val}`);
      }
      continue;
    }

    if (key.indexOf('白平衡') >= 0 || key === 'WB' || key === 'WHITEBALANCE') {
      const wb = wbFromText(val);
      if (wb > 0) pushProp(props, PropId.WB, wb);
      else warnings.push(`认不出白平衡：${val}`);

      const upper = flat(val);
      const kMatch = /(\d{3,5})K/.exec(upper);
      if (wb === 0x8007 && kMatch !== null) {
        pushProp(props, PropId.ColorTemp, Number.parseInt(kMatch[1], 10));
      }
      // 偏移只在这一行里找，避免误伤别的字段
      const rMatch = /R([+-]?\d+)/.exec(upper);
      if (rMatch !== null) pushProp(props, PropId.WBShiftR, Number.parseInt(rMatch[1], 10));
      const bMatch = /B([+-]?\d+)/.exec(upper);
      if (bMatch !== null) pushProp(props, PropId.WBShiftB, Number.parseInt(bMatch[1], 10));
      continue;
    }

    if (key.indexOf('色调曲线') >= 0 || key.indexOf('曲线') >= 0 || key === 'TONECURVE') {
      // 注意：这里不能过 flat()，它会连小数点一起删掉，"H-1.5" 会变成 "H-15"
      const curve = val.replace(/\s/g, '').toUpperCase();
      const h = /H([+-]?\d+(?:\.\d+)?)/.exec(curve);
      const s = /S([+-]?\d+(?:\.\d+)?)/.exec(curve);
      if (h !== null) pushProp(props, PropId.Highlight, Math.round(Number.parseFloat(h[1]) * 10));
      if (s !== null) pushProp(props, PropId.Shadow, Math.round(Number.parseFloat(s[1]) * 10));
      if (h === null && s === null) warnings.push(`认不出色调曲线：${val}`);
      continue;
    }

    if (key.indexOf('动态范围') >= 0 || key === 'DR' || key === 'DYNAMICRANGE') {
      const m = /(\d{3})/.exec(flat(val));
      if (m !== null) {
        const dr = Number.parseInt(m[1], 10);
        if (dr === 100 || dr === 200 || dr === 400) pushProp(props, PropId.DynamicRange, dr);
        else warnings.push(`动态范围只支持 100/200/400：${val}`);
      } else {
        warnings.push(`认不出动态范围：${val}`);
      }
      continue;
    }

    if (key.indexOf('高光') >= 0 || key === 'HIGHLIGHT') {
      const n = num(val);
      if (!Number.isNaN(n)) pushProp(props, PropId.Highlight, Math.round(n * 10));
      continue;
    }

    if (key.indexOf('阴影') >= 0 || key === 'SHADOW') {
      const n = num(val);
      if (!Number.isNaN(n)) pushProp(props, PropId.Shadow, Math.round(n * 10));
      continue;
    }

    if (key.indexOf('色彩效果') >= 0 || key.indexOf('彩色铬') >= 0 ||
        key.indexOf('色彩铬') >= 0 || key === 'COLORCHROME') {
      const e = effectFromText(val);
      // 相机属性是 1 起始：1=关 2=弱 3=强
      if (e >= 0) pushProp(props, PropId.ColorChrome, e + 1);
      else warnings.push(`认不出色彩效果：${val}`);
      continue;
    }

    if (key.indexOf('蓝色') >= 0 || key.indexOf('FXBLUE') >= 0 || key.indexOf('BLUE') >= 0) {
      const e = effectFromText(val);
      if (e >= 0) pushProp(props, PropId.ColorChromeBlue, e + 1);
      else warnings.push(`认不出彩色fx蓝色：${val}`);
      continue;
    }

    if (key === '色彩' || key === '颜色' || key === 'COLOR') {
      const n = num(val);
      if (!Number.isNaN(n)) pushProp(props, PropId.Color, Math.round(n * 10));
      continue;
    }

    if (key.indexOf('锐度') >= 0 || key === 'SHARPNESS') {
      const n = num(val);
      if (!Number.isNaN(n)) pushProp(props, PropId.Sharpness, Math.round(n * 10));
      continue;
    }

    if (key.indexOf('清晰度') >= 0 || key === 'CLARITY') {
      const n = num(val);
      if (!Number.isNaN(n)) pushProp(props, PropId.Clarity, Math.round(n * 10));
      continue;
    }

    if (key.indexOf('降噪') >= 0 || key === 'NR' || key.indexOf('NOISE') >= 0) {
      const n = num(val);
      if (!Number.isNaN(n)) pushProp(props, PropId.HighIsoNR, encodeNR(n));
      continue;
    }

    if (key.indexOf('颗粒') >= 0 || key === 'GRAIN') {
      const g = grainFromText(val);
      if (g >= 0) pushProp(props, PropId.Grain, g);
      else warnings.push(`认不出颗粒效果：${val}`);
      continue;
    }

    if (key.indexOf('平滑肌肤') >= 0 || key.indexOf('肌肤') >= 0 || key.indexOf('SMOOTHSKIN') >= 0) {
      const e = effectFromText(val);
      if (e >= 0) pushProp(props, PropId.SmoothSkin, e + 1);
      continue;
    }

    // 其余带冒号的行当作正文忽略
  }

  if (filmSim < 0) {
    warnings.push('没有识别到胶片模拟，配方可能不完整');
  }
  if (name.length === 0) {
    name = filmSim > 0 ? shortName(filmSim) : 'RECIPE';
  }
  if (name.length > 8) name = name.substring(0, 8);

  // 按相机要求的顺序排好，写动态范围时补上「D-Range 优先关闭」
  let ordered = sortForWrite(props);
  let hasDR = false;
  for (let i = 0; i < ordered.length; i++) {
    if (ordered[i].id === PropId.DynamicRange) hasDR = true;
  }
  if (hasDR) ordered = sortForWrite(ensureDRPriorityOff(ordered));

  const draft: RecipeDraft = {
    name: name,
    props: ordered,
    rows: buildRows(ordered),
    warnings: warnings
  };
  return draft;
}
