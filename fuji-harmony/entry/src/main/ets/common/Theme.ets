/**
 * 主题色板。
 * 亮色：白底 + 蓝色渐变晕染；暗色：深灰 + 浅灰点缀。
 * 跟随系统深/浅色，应用内不提供手动切换。
 */

export interface Palette {
  bg: string;
  bgAlt: string;
  surface: string;
  surfaceBlur: string;
  text: string;
  textDim: string;
  accent: string;
  accentSoft: string;
  border: string;
  glowA: string;
  glowB: string;
  danger: string;
  /** 玻璃容器底色，半透明，配合 backgroundBlurStyle 使用 */
  glass: string;
  /** 玻璃容器内的按钮底色，比容器再亮一层 */
  glassHi: string;
  /** 玻璃描边 */
  glassBorder: string;
}

export const DARK: Palette = {
  bg: '#0E0E12',
  bgAlt: '#191920',
  surface: '#1C1C23',
  surfaceBlur: 'rgba(24, 24, 30, 0.60)',
  text: '#F2F2F6',
  textDim: '#8B8B96',
  accent: '#7C9CFF',
  accentSoft: 'rgba(124, 156, 255, 0.14)',
  border: 'rgba(255, 255, 255, 0.07)',
  glowA: 'rgba(124, 156, 255, 0.20)',
  glowB: 'rgba(168, 130, 255, 0.14)',
  danger: '#FF7A6B',
  glass: 'rgba(32, 32, 40, 0.50)',
  glassHi: 'rgba(255, 255, 255, 0.10)',
  glassBorder: 'rgba(255, 255, 255, 0.10)'
};

export const LIGHT: Palette = {
  bg: '#F5F7FC',
  bgAlt: '#FFFFFF',
  surface: '#FFFFFF',
  surfaceBlur: 'rgba(255, 255, 255, 0.64)',
  text: '#17171C',
  textDim: '#71717D',
  accent: '#3B6FF6',
  accentSoft: 'rgba(59, 111, 246, 0.10)',
  border: 'rgba(16, 24, 48, 0.07)',
  glowA: 'rgba(79, 140, 255, 0.26)',
  glowB: 'rgba(150, 116, 255, 0.18)',
  danger: '#E5484D',
  glass: 'rgba(255, 255, 255, 0.56)',
  glassHi: 'rgba(255, 255, 255, 0.82)',
  glassBorder: 'rgba(16, 24, 48, 0.07)'
};

/** 亮色/暗色统一取色入口 */
export function paletteOf(dark: boolean): Palette {
  return dark ? DARK : LIGHT;
}
