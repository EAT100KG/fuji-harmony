import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FujiSession } from '../model/FujiSession';
import { UsbLink } from '../model/UsbLink';
import { formatOf, kindByExt, labelByExt } from '../model/Ptp';
import { PhotoItem, ObjectInfo, FileKind, RawProp, RecipeSlot, RecipeRow } from '../model/Types';
import { buildRows } from '../model/Recipe';
import { parseRecipeText, RecipeDraft } from '../model/RecipeText';
import { Palette, paletteOf } from '../common/Theme';

const TYPE_OPTIONS: string[] = ['全部', '照片', 'RAW', '视频'];
const DATE_OPTIONS: string[] = ['全部', '今天', '近 7 天', '近 30 天', '今年'];
const SORT_OPTIONS: string[] = ['时间 ↓', '时间 ↑', '大小 ↓', '大小 ↑', '名称 A→Z', '名称 Z→A'];

/** 单个文件卡片 */
@Component
struct PhotoCell {
  @ObjectLink item: PhotoItem;
  @StorageProp('isDark') isDark: boolean = true;
  onToggle: (handle: number) => void = (h: number) => {};
  onPreview: (handle: number) => void = (h: number) => {};

  private c(): Palette {
    return paletteOf(this.isDark);
  }

  private thumbPm(): image.PixelMap {
    return this.item.thumb as image.PixelMap;
  }

  private label(): string {
    if (this.item.label.length > 0) {
      return this.item.label === 'JPEG' ? 'JPG' : this.item.label;
    }
    const f = formatOf(this.item.format);
    if (f.kind === FileKind.Raw) return 'RAF';
    if (f.kind === FileKind.Video) return 'VID';
    return f.label === 'JPEG' ? 'JPG' : f.label;
  }

  private sizeText(): string {
    const n = this.item.size;
    if (n <= 0) return '0 B';
    if (n < 1024) return `${n} B`;
    if (n < 1048576) return `${Math.round(n / 1024)} KB`;
    return `${(n / 1048576).toFixed(1)} MB`;
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.item.thumb !== null) {
          Image(this.thumbPm())
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          // 占位符居中，否则会被卡片圆角裁掉
          Column() {
            Text(this.item.kind === FileKind.Video ? '▶' : this.label())
              .fontSize(this.item.kind === FileKind.Video ? 18 : 10)
              .fontColor(this.c().textDim)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }

        if (this.item.selected) {
          Text('✓')
            .fontSize(11)
            .fontColor(Color.White)
            .width(18)
            .height(18)
            .textAlign(TextAlign.Center)
            .borderRadius(9)
            .backgroundColor(this.c().accent)
            .margin(5)
        }

        Row() {
          Blank()
          Text('⤢')
            .fontSize(11)
            .fontColor(Color.White)
            .width(22)
            .height(22)
            .textAlign(TextAlign.Center)
            .borderRadius(11)
            .backgroundColor('rgba(0,0,0,0.42)')
            .margin({ top: 4, right: 4 })
            .onClick(() => this.onPreview(this.item.handle))
        }
        .width('100%')
        .height(30)
      }
      .width('100%')
      .aspectRatio(4 / 3)
      .backgroundColor(this.c().bgAlt)
      .borderRadius(14)
      .clip(true)
      .border({
        width: this.item.selected ? 2 : 0.5,
        color: this.item.selected ? this.c().accent : this.c().border,
        radius: 14
      })

      Text(this.item.filename)
        .fontSize(10)
        .fontColor(this.c().text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 5 })

      Text(this.sizeText())
        .fontSize(9)
        .fontColor(this.c().textDim)
        .maxLines(1)
        .width('100%')
    }
    .padding(3)
    .onClick(() => this.onToggle(this.item.handle))
  }
}

@Entry
@Component
struct Index {
  /* ---------- 主题（跟随系统，无手动开关） ---------- */
  @StorageProp('isDark') isDark: boolean = true;

  /* ---------- 安全区 ---------- */
  @StorageProp('topSafePx') @Watch('onSafeChanged') topSafePx: number = 0;
  @StorageProp('bottomSafePx') @Watch('onSafeChanged') bottomSafePx: number = 0;
  @State topPad: number = 0;
  @State bottomPad: number = 0;

  /* ---------- 页面状态 ---------- */
  @State stage: string = 'connect';      // connect | loading | gallery | recipe
  @State camName: string = '';
  @State statusText: string = '未连接';
  @State connected: boolean = false;
  @State busy: boolean = false;
  @State phase: string = '就绪';
  @State progress: number = 0;

  /* ---------- 数据 ---------- */
  @State items: PhotoItem[] = [];
  @State viewItems: PhotoItem[] = [];
  @State @Watch('onSelChanged') selectedCount: number = 0;
  @State selectedSize: number = 0;

  /* ---------- 筛选排序 ---------- */
  @State typeIndex: number = 0;
  @State dateIndex: number = 0;
  @State sortIndex: number = 0;
  @State showFilter: boolean = false;

  /* ---------- 浮动底栏 ---------- */
  @State barHidden: boolean = false;
  /** 动画结束后把底栏从树上摘掉，避免半透明材质留下残影 */
  @State barGone: boolean = false;

  /* ---------- 预览 ---------- */
  @State previewIndex: number = -1;
  @State previewImage: image.PixelMap | null = null;
  @State previewNote: string = '';
  @State previewSelected: boolean = false;

  /* ---------- 导出 ---------- */
  @State exporting: boolean = false;
  @State exportDone: number = 0;
  @State exportTotal: number = 0;
  @State exportName: string = '';
  @State exportBytes: number = 0;        // 已下载字节
  @State exportBytesTotal: number = 0;   // 待下载总字节
  @State exportSpeed: number = 0;        // 平滑后的瞬时速率 B/s
  @State exportPct: number = 0;          // 0~100，按字节算
  @State galleryCount: number = 0;
  @State sandboxPending: number = 0;
  @State importing: boolean = false;
  @State sandboxCount: number = 0;

  /* ---------- 配方 ---------- */
  @State camMode: string = '';            // files | recipe
  @State slots: RecipeSlot[] = [];
  @State slotIndex: number = 0;
  @State recipeRows: RecipeRow[] = [];
  @State recipeError: string = '';

  /* ---------- 配方导入 ---------- */
  @State showImport: boolean = false;
  @State importText: string = '';
  @State draftProps: RawProp[] = [];
  @State draftRows: RecipeRow[] = [];
  @State draftName: string = '';
  @State draftWarnings: string[] = [];
  @State targetSlot: number = 1;
  @State writing: boolean = false;
  @State writeMsg: string = '';
  @State lastBackup: RawProp[] = [];
  @State lastBackupName: string = '';
  @State lastBackupSlot: number = 0;

  /* ---------- 日志 ---------- */
  @State logLines: string[] = [];
  @State showLog: boolean = false;

  private session: FujiSession | null = null;
  private logs: string[] = [];
  private thumbLoaded: number[] = [];
  private stripScroller: Scroller = new Scroller();
  private gridScroller: Scroller = new Scroller();
  private lastOffset: number = 0;
  private thumbMiss: number = 0;
  private exportBaseBytes: number = 0;
  private exportBytesPrev: number = 0;
  private exportTimePrev: number = 0;
  private backArmed: boolean = false;
  private pulse: number = 1;

  aboutToAppear(): void {
    this.topPad = px2vp(this.topSafePx);
    this.bottomPad = px2vp(this.bottomSafePx);
    this.countSandboxFiles();
  }

  onSafeChanged(): void {
    this.topPad = px2vp(this.topSafePx);
    this.bottomPad = px2vp(this.bottomSafePx);
  }

  onBackPress(): boolean {
    if (this.exporting) return true;
    if (this.previewIndex >= 0) {
      this.closePreview();
      return true;
    }
    if (this.stage === 'gallery' || this.stage === 'recipe') {
      this.stage = 'connect';
      this.doDisconnect();
      return true;
    }
    if (this.backArmed) return false;
    this.backArmed = true;
    promptAction.showToast({ message: '再按一次返回退出', duration: 1500 });
    setTimeout(() => { this.backArmed = false; }, 2000);
    return true;
  }

  private c(): Palette {
    return paletteOf(this.isDark);
  }

  /** 有选中项时底栏常驻，不跟随滑动隐藏 */
  onSelChanged(): void {
    if (this.selectedCount > 0) this.setBarHidden(false);
  }

  /**
   * 底栏显隐。隐藏动画跑完把组件从树上摘掉 ——
   * 否则 backgroundBlurStyle 的材质层会留下一条半透明残影。
   */
  private setBarHidden(hide: boolean): void {
    if (hide) {
      if (this.barHidden) return;
      this.barHidden = true;
      setTimeout(() => {
        if (this.barHidden) this.barGone = true;
      }, 240);
    } else {
      if (!this.barHidden && !this.barGone) return;
      this.barGone = false;
      setTimeout(() => {
        this.barHidden = false;
      }, 16);
    }
  }

  /* ================= 工具 ================= */

  private appendLog(msg: string): void {
    const d = new Date();
    const pad = (n: number): string => (n < 10 ? '0' + n : '' + n);
    const line = `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}.` +
                 `${d.getMilliseconds()}  ${msg}`;
    this.logs.push(line);
    hilog.info(0x0000, 'FujiTransfer', '%{public}s', line);
    if (this.logs.length > 300) this.logs.shift();
    this.logLines = this.logs.slice();
  }

  private errText(err: Object): string {
    if (err instanceof Error) return err.message;
    return JSON.stringify(err);
  }

  /** 每 400ms 采一次样，做指数平滑，避免数字乱跳 */
  private tickSpeed(): void {
    const now = Date.now();
    const dt = now - this.exportTimePrev;
    if (dt < 400) return;
    const inst = (this.exportBytes - this.exportBytesPrev) * 1000 / dt;
    this.exportSpeed = this.exportSpeed > 0
      ? this.exportSpeed * 0.55 + inst * 0.45
      : inst;
    this.exportBytesPrev = this.exportBytes;
    this.exportTimePrev = now;
  }

  /**
   * 把沙盒里的文件导入系统相册。
   *
   * 需要 WRITE_IMAGEVIDEO 权限，普通应用拿不到，
   * 只能靠 SaveButton 安全控件在点击时换取临时授权。
   */
  private sandboxDir(): string {
    const ctx = getContext(this) as common.UIAbilityContext;
    return ctx.filesDir + '/photos';
  }

  /** 统计应用目录里还留着多少没入库的文件 */
  private countSandboxFiles(): void {
    try {
      const dir = this.sandboxDir();
      if (!fs.accessSync(dir)) {
        this.sandboxPending = 0;
        return;
      }
      this.sandboxPending = fs.listFileSync(dir).length;
    } catch (e) {
      this.sandboxPending = 0;
    }
  }

  /** 把应用目录里遗留的文件全部导入相册，成功一个删一个 */
  private async importSandbox(): Promise<void> {
    if (this.importing) return;
    this.importing = true;
    const dir = this.sandboxDir();
    let ok = 0;
    let fail = 0;
    try {
      const names = fs.listFileSync(dir);
      for (let i = 0; i < names.length; i++) {
        const n = names[i];
        const path = `${dir}/${n}`;
        const isVideo = /\.(mov|mp4|avi)$/i.test(n);
        if (await this.saveToGallery(path, isVideo)) {
          ok++;
          try { fs.unlinkSync(path); } catch (e) { }
        } else {
          fail++;
        }
      }
    } catch (err) {
      this.appendLog('导入相册异常：' + this.errText(err));
    }
    this.importing = false;
    this.countSandboxFiles();
    promptAction.showToast({
      message: fail > 0 ? `存入 ${ok} 个，失败 ${fail} 个` : `已存入相册 ${ok} 个`,
      duration: 4000
    });
  }

  private async saveToGallery(filePath: string, isVideo: boolean): Promise<boolean> {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const helper = photoAccessHelper.getPhotoAccessHelper(ctx);
      const uri = fileUri.getUriFromPath(filePath);
      const req = isVideo
        ? photoAccessHelper.MediaAssetChangeRequest.createVideoAssetRequest(ctx, uri)
        : photoAccessHelper.MediaAssetChangeRequest.createImageAssetRequest(ctx, uri);
      await helper.applyChanges(req);
      return true;
    } catch (err) {
      this.appendLog('存入相册失败：' + this.errText(err));
      return false;
    }
  }

  private fmtSize(n: number): string {
    if (n <= 0) return '0 B';
    if (n < 1024) return `${n} B`;
    if (n < 1048576) return `${Math.round(n / 1024)} KB`;
    if (n < 1073741824) return `${(n / 1048576).toFixed(1)} MB`;
    return `${(n / 1073741824).toFixed(2)} GB`;
  }

  private parsePtpDate(v: string): number {
    if (v.length < 15) return 0;
    const y = Number.parseInt(v.substring(0, 4), 10);
    const mo = Number.parseInt(v.substring(4, 6), 10);
    const d = Number.parseInt(v.substring(6, 8), 10);
    const h = Number.parseInt(v.substring(9, 11), 10);
    const mi = Number.parseInt(v.substring(11, 13), 10);
    const se = Number.parseInt(v.substring(13, 15), 10);
    if (Number.isNaN(y) || Number.isNaN(mo) || Number.isNaN(d)) return 0;
    return new Date(y, mo - 1, d, h, mi, se).getTime();
  }

  private matchType(it: PhotoItem): boolean {
    if (this.typeIndex === 0) return true;
    if (this.typeIndex === 1) return it.kind === FileKind.Image;
    if (this.typeIndex === 2) return it.kind === FileKind.Raw;
    return it.kind === FileKind.Video;
  }

  private matchDate(it: PhotoItem): boolean {
    if (this.dateIndex === 0) return true;
    if (it.captureMs <= 0) return false;
    const now = new Date();
    const day = 86400000;
    if (this.dateIndex === 1) {
      return it.captureMs >= new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    }
    if (this.dateIndex === 2) return now.getTime() - it.captureMs <= 7 * day;
    if (this.dateIndex === 3) return now.getTime() - it.captureMs <= 30 * day;
    return new Date(it.captureMs).getFullYear() === now.getFullYear();
  }

  private applyView(): void {
    const out: PhotoItem[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const it = this.items[i];
      if (this.matchType(it) && this.matchDate(it)) out.push(it);
    }
    out.sort((a: PhotoItem, b: PhotoItem): number => {
      if (this.sortIndex === 0) return b.captureMs - a.captureMs;
      if (this.sortIndex === 1) return a.captureMs - b.captureMs;
      if (this.sortIndex === 2) return b.size - a.size;
      if (this.sortIndex === 3) return a.size - b.size;
      if (this.sortIndex === 4) return a.filename.localeCompare(b.filename);
      return b.filename.localeCompare(a.filename);
    });
    this.viewItems = out;
  }

  private safePreview(): image.PixelMap {
    return this.previewImage as image.PixelMap;
  }

  private pmOf(it: PhotoItem): image.PixelMap {
    return it.thumb as image.PixelMap;
  }

  private labelOf(it: PhotoItem): string {
    if (it.label.length > 0) {
      return it.label === 'JPEG' ? 'JPG' : it.label;
    }
    const f = formatOf(it.format);
    if (f.kind === FileKind.Raw) return 'RAF';
    if (f.kind === FileKind.Video) return 'VID';
    return f.label === 'JPEG' ? 'JPG' : f.label;
  }

  private currentHandle(): number {
    if (this.previewIndex < 0 || this.previewIndex >= this.viewItems.length) return -1;
    return this.viewItems[this.previewIndex].handle;
  }

  private stripStart(): number {
    return Math.max(0, this.previewIndex - 40);
  }

  private stripItems(): PhotoItem[] {
    if (this.viewItems.length === 0) return [];
    const start = this.stripStart();
    const end = Math.min(this.viewItems.length, this.previewIndex + 41);
    return this.viewItems.slice(start, end);
  }

  private viewIndexOf(handle: number): number {
    for (let i = 0; i < this.viewItems.length; i++) {
      if (this.viewItems[i].handle === handle) return i;
    }
    return -1;
  }

  /**
   * 解码图片。
   *
   * maxEdge 指定最长边上限：4000 万像素的 HEIF 直接解成 RGBA 要吃掉 160MB，
   * 大概率内存不足报错。按显示尺寸缩放解码能绕开这个问题。
   */
  /**
   * 解码图片，多档重试。
   *
   * 富士 HEIF 是 7728×5152（约 4000 万像素），解成 RGBA8888 要 159 MB，
   * 手机很可能分配不出来。这里从「按显示尺寸缩放」一路退到「小尺寸」，
   * 哪档成功用哪档。
   */
  private async decodeImage(bytes: Uint8Array, maxEdge: number): Promise<image.PixelMap | null> {
    const copy = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);

    // 先问尺寸，问不到就按常见的大图尺寸猜
    let w = 4000;
    let h = 3000;
    let probe: image.ImageSource | null = null;
    try {
      probe = image.createImageSource(copy as ArrayBuffer);
      const info: image.ImageInfo = await probe.getImageInfo();
      w = info.size.width;
      h = info.size.height;
      this.appendLog(`图片 ${w}×${h}，${this.fmtSize(bytes.length)}`);
    } catch (e) {
      this.appendLog('读尺寸失败，按 4000×3000 估算');
    } finally {
      if (probe !== null) {
        try { await probe.release(); } catch (e) { }
      }
    }

    const longest = w > h ? w : h;
    const steps: number[] = [];
    if (longest > maxEdge) steps.push(maxEdge);
    if (longest > 1600 && maxEdge > 1600) steps.push(1600);
    steps.push(1200);
    steps.push(0);          // 0 = 不缩放，原尺寸

    for (let i = 0; i < steps.length; i++) {
      const edge = steps[i];
      let src: image.ImageSource | null = null;
      try {
        src = image.createImageSource(copy as ArrayBuffer);
        let opts: image.DecodingOptions = { editable: false };
        if (edge > 0 && longest > edge) {
          const k = edge / longest;
          opts = {
            editable: false,
            desiredSize: { width: Math.round(w * k), height: Math.round(h * k) }
          };
        }
        const pm: image.PixelMap = await src.createPixelMap(opts);
        if (i > 0) this.appendLog(`第 ${i + 1} 档解码成功（最长边 ${edge > 0 ? edge : '原始'}）`);
        return pm;
      } catch (err) {
        const tag = edge > 0 ? `最长边 ${edge}` : '原尺寸';
        this.appendLog(`解码失败[${tag}]：${this.errText(err)}`);
      } finally {
        if (src !== null) {
          try { await src.release(); } catch (e) { }
        }
      }
    }
    this.appendLog(`四种档位都解不开，头部 ${this.hexHead(bytes)}`);
    return null;
  }


  /** 打印前 12 字节，用来判断拿到的到底是不是图片容器 */
  private hexHead(bytes: Uint8Array): string {
    const n = Math.min(12, bytes.length);
    let s = '';
    for (let i = 0; i < n; i++) {
      const b = bytes[i];
      s += (b >= 32 && b < 127) ? String.fromCharCode(b) : '.';
    }
    return s;
  }

  private async fetchFull(it: PhotoItem,
                          onProgress: (got: number, total: number) => void): Promise<Uint8Array> {
    const s = this.session;
    if (s === null) throw new Error('未连接');
    const chunkSize = 1024 * 1024;
    const canPartial = s.operations.indexOf(0x101B) >= 0;

    if (canPartial && it.size > 0) {
      const parts: Uint8Array[] = [];
      let got = 0;
      while (got < it.size) {
        const want = Math.min(chunkSize, it.size - got);
        const chunk = await s.partialObject(it.handle, got, want);
        if (chunk.length === 0) break;
        parts.push(chunk);
        got += chunk.length;
        onProgress(got, it.size);
      }
      if (parts.length > 0) {
        const out = new Uint8Array(got);
        let off = 0;
        for (let i = 0; i < parts.length; i++) {
          out.set(parts[i], off);
          off += parts[i].length;
        }
        return out;
      }
    }
    const whole = await s.fullObject(it.handle);
    onProgress(whole.length, whole.length);
    return whole;
  }

  /* ================= 连接 ================= */

  private async doConnect(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.stage = 'loading';
    this.phase = '正在连接相机…';
    this.progress = 0;

    try {
      const link = new UsbLink((m: string) => this.appendLog(m));
      const session = new FujiSession(link, (m: string) => this.appendLog(m));
      const name = await session.connect();
      this.session = session;
      this.connected = true;
      this.camName = name;
      this.statusText = name;

      // 自动识别相机处在哪个 USB 模式
      this.phase = '识别连接模式…';
      const mode = await session.detectMode();
      this.camMode = mode;

      if (mode === 'recipe') {
        this.phase = '读取配方槽位…';
        const slots = await session.scanSlots((i: number, t: number) => {
          this.phase = `读取槽位 C${i} / ${t}`;
        });
        this.slots = slots;
        this.slotIndex = 0;
        this.recipeRows = slots.length > 0 ? buildRows(slots[0].props) : [];
        this.recipeError = slots.length === 0 ? '没有读到任何槽位' : '';
        this.progress = 100;
        this.stage = 'recipe';
        return;
      }

      this.phase = '读取存储卡…';
      const stores = await session.storageIDs();
      if (stores.length === 0) {
        this.phase = '相机里没有可读存储卡';
        this.busy = false;
        return;
      }

      let chosen = stores[0];
      let infos = await session.listAll(chosen, (f: number, d: number) => {
        this.phase = `读取中　${f}`;
      });
      if (infos.length === 0) {
        for (let i = 1; i < stores.length; i++) {
          const got = await session.listAll(stores[i], (f: number, d: number) => {
            this.phase = `读取中　${f}`;
          });
          if (got.length > 0) {
            chosen = stores[i];
            infos = got;
            break;
          }
        }
      }

      if (infos.length === 0) {
        this.phase = '该存储没有文件';
        this.busy = false;
        return;
      }

      const list: PhotoItem[] = [];
      for (let i = infos.length - 1; i >= 0; i--) {
        const o: ObjectInfo = infos[i];
        const f = formatOf(o.format);
        // 相机对 HEIF（富士存成 .HIF）上报的格式码不固定，认不出就用扩展名兜底，
        // 否则会被归成「其他」，缩略图那一步直接跳过
        let kind = f.kind;
        let label = f.label;
        if (kind === FileKind.Other) {
          const ek = kindByExt(o.filename);
          if (ek.length > 0) {
            kind = ek;
            label = labelByExt(o.filename);
          }
        }
        const item = new PhotoItem();
        item.handle = o.handle;
        item.filename = o.filename;
        item.size = o.size;
        item.format = o.format;
        item.kind = kind;
        item.label = label;
        item.width = o.width;
        item.height = o.height;
        item.date = '';
        item.captureMs = this.parsePtpDate(o.captureDate);
        item.selected = false;
        item.thumb = null;
        list.push(item);
      }

      this.items = list;
      this.thumbLoaded = [];
      this.typeIndex = 0;
      this.dateIndex = 0;
      this.sortIndex = 0;
      this.applyView();
      this.phase = `共 ${list.length} 个文件`;
      this.progress = 100;

      this.barHidden = false;
      this.barGone = false;
      this.lastOffset = 0;
      this.stage = 'gallery';
      this.loadThumbsInRange(0, Math.min(11, this.viewItems.length - 1));
    } catch (err) {
      const msg = this.errText(err);
      this.appendLog('连接失败：' + msg);
      promptAction.showToast({ message: msg, duration: 5000 });
      if (this.session !== null) {
        await this.session.close();
        this.session = null;
      }
      this.connected = false;
      this.stage = 'connect';
    } finally {
      this.busy = false;
    }
  }

  private async doDisconnect(): Promise<void> {
    if (this.session !== null) {
      await this.session.close();
      this.session = null;
    }
    this.connected = false;
    this.camName = '';
    this.statusText = '未连接';
    this.items = [];
    this.viewItems = [];
    this.thumbLoaded = [];
    this.selectedCount = 0;
    this.slots = [];
    this.recipeRows = [];
    this.slotIndex = 0;
    this.camMode = '';
    this.phase = '就绪';
    this.progress = 0;
    this.closePreview();
  }

  /* ================= 缩略图 ================= */

  private async loadThumbsInRange(first: number, last: number): Promise<void> {
    for (let i = first; i <= last; i++) {
      await this.loadThumbAt(i);
    }
  }

  private async loadThumbAt(index: number): Promise<void> {
    if (index < 0 || index >= this.viewItems.length) return;
    if (this.thumbLoaded.indexOf(index) >= 0) return;
    const s = this.session;
    if (s === null) return;

    this.thumbLoaded.push(index);
    const it = this.viewItems[index];
    if (it.kind !== FileKind.Image && it.kind !== FileKind.Raw && it.kind !== FileKind.Video) return;

    const bytes = await s.thumb(it.handle);
    if (bytes === null || bytes.length === 0) {
      // 只记前几条，避免整卡没缩略图时刷屏
      if (this.thumbMiss < 6) {
        this.thumbMiss++;
        this.appendLog(`相机未提供缩略图：${it.filename}（${this.labelOf(it)}）`);
      }
      return;
    }
    const pm = await this.decodeImage(bytes, 720);
    if (pm === null) return;
    this.viewItems[index].thumb = pm;
  }

  /* ================= 选择 ================= */

  private toggleByHandle(handle: number): void {
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].handle === handle) {
        this.items[i].selected = !this.items[i].selected;
        this.recount();
        return;
      }
    }
  }

  private recount(): void {
    let n = 0;
    let bytes = 0;
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].selected) {
        n++;
        bytes += this.items[i].size;
      }
    }
    this.selectedCount = n;
    this.selectedSize = bytes;
  }

  private selectAll(): void {
    for (let i = 0; i < this.viewItems.length; i++) this.viewItems[i].selected = true;
    this.recount();
  }

  private clearAll(): void {
    for (let i = 0; i < this.viewItems.length; i++) this.viewItems[i].selected = false;
    this.recount();
  }

  /* ================= 预览 ================= */

  private openPreviewByHandle(handle: number): void {
    const i = this.viewIndexOf(handle);
    if (i >= 0) this.openPreview(i);
  }

  private async openPreview(index: number): Promise<void> {
    if (index < 0 || index >= this.viewItems.length) return;
    this.previewIndex = index;
    const it = this.viewItems[index];
    this.previewImage = it.thumb;
    this.previewNote = '';
    this.previewSelected = it.selected;

    const local = index - Math.max(0, index - 40);
    setTimeout(() => {
      try {
        this.stripScroller.scrollToIndex(local, true, ScrollAlign.CENTER);
      } catch (e) {
      }
    }, 60);

    await this.loadPreviewImage(index);
  }

  private async loadPreviewImage(index: number): Promise<void> {
    const s = this.session;
    if (s === null) return;
    const it = this.viewItems[index];

    if (it.kind !== FileKind.Image) {
      this.previewNote = it.kind === FileKind.Raw
        ? 'RAW 无法在应用内解码，仅显示缩略图'
        : '视频不支持原图预览，仅显示首帧';
      return;
    }

    this.previewNote = '加载原图…';
    try {
      const data = await this.fetchFull(it, (got: number, total: number) => {
        const pct = total > 0 ? Math.round(got / total * 100) : 0;
        this.previewNote = `加载原图… ${pct}%`;
      });
      const pm = await this.decodeImage(data, 2400);
      if (pm !== null) {
        this.previewImage = pm;
        this.previewNote = '';
      } else {
        // 富士的 HEIF 是 10-bit（ftyp: heix），鸿蒙的解码器只认 8-bit heic
        this.previewNote = it.label === 'HEIF'
          ? 'HEIC 为 10-bit 格式，系统解码器不支持预览，可直接下载'
          : '原图解码失败';
        const short = data.length < it.size ? '（数据不完整）' : '';
        this.appendLog(`原图 ${data.length} B / 声明 ${it.size} B${short}`);
      }
    } catch (err) {
      this.previewNote = '加载失败：' + this.errText(err);
    }
  }

  private closePreview(): void {
    this.previewIndex = -1;
    this.previewImage = null;
    this.previewNote = '';
  }

  private async previewStep(delta: number): Promise<void> {
    const next = this.previewIndex + delta;
    if (next < 0 || next >= this.viewItems.length) return;
    await this.openPreview(next);
  }

  private togglePreviewSelect(): void {
    if (this.previewIndex < 0 || this.previewIndex >= this.viewItems.length) return;
    const it = this.viewItems[this.previewIndex];
    it.selected = !it.selected;
    this.previewSelected = it.selected;
    this.recount();
  }

  /* ================= 导出 ================= */

  private async startExport(): Promise<void> {
    const s = this.session;
    if (s === null) {
      promptAction.showToast({ message: '请先连接相机' });
      return;
    }
    const picked: PhotoItem[] = [];
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].selected) picked.push(this.items[i]);
    }
    if (picked.length === 0) {
      promptAction.showToast({ message: '还没有选择文件' });
      return;
    }

    let totalBytes = 0;
    for (let i = 0; i < picked.length; i++) totalBytes += picked[i].size;

    this.exporting = true;
    this.exportTotal = picked.length;
    this.exportDone = 0;
    this.exportName = picked[0].filename;
    this.exportBytes = 0;
    this.exportBytesTotal = totalBytes;
    this.exportSpeed = 0;
    this.exportPct = 0;
    this.exportBaseBytes = 0;
    this.exportBytesPrev = 0;
    this.exportTimePrev = Date.now();
    this.galleryCount = 0;
    this.sandboxCount = 0;

    const ctx = getContext(this) as common.UIAbilityContext;
    const dir = ctx.filesDir + '/photos';
    try {
      if (!fs.accessSync(dir)) fs.mkdirSync(dir);
    } catch (err) {
      this.appendLog('创建目录失败：' + this.errText(err));
    }

    let failed = 0;
    for (let i = 0; i < picked.length; i++) {
      const it = picked[i];
      this.exportName = it.filename;
      try {
        const data = await this.fetchFull(it, (got: number, total: number) => {
          this.exportBytes = this.exportBaseBytes + got;
          if (this.exportBytesTotal > 0) {
            const p = this.exportBytes / this.exportBytesTotal * 100;
            this.exportPct = p > 100 ? 100 : p;
          }
          this.tickSpeed();
        });
        const safeName = it.filename.replace(/[/\\:*?"<>|]/g, '_');
        const file = fs.openSync(`${dir}/${safeName}`, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        fs.writeSync(file.fd, data.buffer);
        fs.closeSync(file);

        // 下载完立刻入库，尽量落在 SaveButton 的临时授权窗口内
        const path = `${dir}/${safeName}`;
        const intoGallery = await this.saveToGallery(path, it.kind === FileKind.Video);
        if (intoGallery) {
          this.galleryCount++;
          try { fs.unlinkSync(path); } catch (e) { }
          this.appendLog(`已存入相册 ${safeName}（${this.fmtSize(data.length)}）`);
        } else {
          this.sandboxCount++;
          this.appendLog(`留在应用目录 ${safeName}（${this.fmtSize(data.length)}）`);
        }
      } catch (err) {
        failed++;
        this.appendLog(`失败 ${it.filename}：` + this.errText(err));
      }
      this.exportBaseBytes += it.size;
      this.exportBytes = this.exportBaseBytes;
      this.exportDone = i + 1;
    }

    setTimeout(() => {
      this.exporting = false;
      this.exportSpeed = 0;
      this.progress = 0;
      let msg = `已存入相册 ${this.galleryCount} 个`;
      if (this.sandboxCount > 0) msg += `，${this.sandboxCount} 个留在应用目录`;
      if (failed > 0) msg += `，失败 ${failed} 个`;
      promptAction.showToast({ message: msg, duration: 4000 });
    }, 500);
  }

  /* ================= 背景 ================= */

  @Builder
  backgroundLayer() {
    Column() {
      // 顶部蓝色晕染
      Column()
        .width('100%')
        .height('46%')
        .linearGradient({
          angle: 178,
          colors: [[this.c().glowA, 0], ['rgba(0,0,0,0)', 1]]
        })

      Blank()

      // 底部紫色晕染
      Column()
        .width('100%')
        .height('40%')
        .linearGradient({
          angle: 358,
          colors: [[this.c().glowB, 0], ['rgba(0,0,0,0)', 1]]
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.c().bg)
  }

  /* ================= 连接页 ================= */

  @Builder
  connectPage() {
    Column() {
      Blank()

      Stack({ alignContent: Alignment.Center }) {
        // 外圈光晕
        Column()
          .width(132).height(132)
          .borderRadius(66)
          .backgroundColor(this.c().accentSoft)

        // 机身
        Column()
          .width(64).height(46)
          .borderRadius(13)
          .border({ width: 2.5, color: this.c().accent })

        // 镜头（用 borderRadius 画环，比 Circle+border 稳）
        Column()
          .width(22).height(22)
          .borderRadius(11)
          .border({ width: 2.5, color: this.c().accent })

        // 取景器凸起：机身左上角在 (34,43)，宽 64，凸起宽 22 → x = 34+21
        Row()
          .width(22).height(7)
          .borderRadius({ topLeft: 4, topRight: 4 })
          .backgroundColor(this.c().accent)
          .position({ x: 55, y: 36 })
      }
      .width(132)
      .height(132)

      Text('连接相机')
        .fontSize(24)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.c().text)
        .margin({ top: 28 })

      Text('USB 数据线直连，读取存储卡')
        .fontSize(13)
        .fontColor(this.c().textDim)
        .margin({ top: 8 })

      Button('开始连接')
        .width(200)
        .height(48)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .backgroundColor(this.c().accent)
        .borderRadius(24)
        .margin({ top: 36 })
        .onClick(() => this.doConnect())

      if (this.sandboxPending > 0) {
        Column() {
          Text(`应用目录还有 ${this.sandboxPending} 个文件没进相册`)
            .fontSize(12)
            .fontColor(this.c().text)
          // 安全控件不支持 margin，外面套一层 Row 来控制间距
          Row() {
            SaveButton({
              icon: SaveIconStyle.FULL_FILLED,
              text: SaveDescription.SAVE,
              buttonType: ButtonType.Capsule
            })
              .fontSize(12.5)
              .fontColor(Color.White)
              .backgroundColor(this.c().accent)
              .width(120)
              .height(34)
              .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
                if (result !== SaveButtonOnClickResult.SUCCESS) {
                  promptAction.showToast({ message: '未获得相册写入授权' });
                  return;
                }
                this.importSandbox();
              })
          }
          .margin({ top: 8 })
        }
        .padding({ left: 18, right: 18, top: 14, bottom: 14 })
        .borderRadius(16)
        .backgroundColor(this.c().glass)
        .border({ width: 0.5, color: this.c().glassBorder })
        .margin({ bottom: 18 })
      }

      Blank()

      Text('连接模式 · USB CARD READER')
        .fontSize(11)
        .fontColor(this.c().textDim)
        .opacity(0.8)
        .margin({ bottom: this.bottomPad + 28 })
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topPad })
  }

  /* ================= 加载页 ================= */

  @Builder
  loadingPage() {
    Column() {
      Blank()

      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(96).height(96)
          .fill(this.c().accentSoft)
          .scale({ x: this.pulse, y: this.pulse })
          .animation({
            duration: 1400,
            curve: Curve.EaseInOut,
            iterations: -1,
            playMode: PlayMode.Alternate
          })
        LoadingProgress()
          .width(52).height(52)
          .color(this.c().accent)
      }
      .width(120)
      .height(120)

      Text(this.phase)
        .fontSize(13)
        .fontColor(this.c().textDim)
        .margin({ top: 24 })
        .textAlign(TextAlign.Center)
        .padding({ left: 32, right: 32 })

      Blank()
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topPad })
    .onAppear(() => {
      animateTo({
        duration: 1400,
        curve: Curve.EaseInOut,
        iterations: -1,
        playMode: PlayMode.Alternate
      }, () => {
        this.pulse = 1.14;
      });
    })
  }

  /* ================= 配方页 ================= */

  private selectSlot(i: number): void {
    if (i < 0 || i >= this.slots.length) return;
    this.slotIndex = i;
    this.recipeRows = buildRows(this.slots[i].props);
  }

  private currentSlotOk(): boolean {
    if (this.slotIndex < 0 || this.slotIndex >= this.slots.length) return false;
    return this.slots[this.slotIndex].ok;
  }

  private openImport(): void {
    this.targetSlot = this.slotIndex >= 0 ? this.slotIndex + 1 : 1;
    this.writeMsg = '';
    this.showImport = true;
  }

  private doParse(): void {
    const d: RecipeDraft = parseRecipeText(this.importText);
    this.draftProps = d.props;
    this.draftRows = d.rows;
    this.draftName = d.name;
    this.draftWarnings = d.warnings;
    this.writeMsg = d.props.length === 0
      ? '没认出任何参数，确认格式是「参数：值」'
      : '';
  }

  private async doWrite(): Promise<void> {
    const s = this.session;
    if (s === null || this.writing) return;
    if (this.draftProps.length === 0) {
      this.writeMsg = '先点「识别」';
      return;
    }
    this.writing = true;
    this.writeMsg = '正在写入…';
    try {
      const r = await s.writeRecipe(this.targetSlot, this.draftName, this.draftProps);
      this.lastBackup = r.backup;
      this.lastBackupName = r.backupName;
      this.lastBackupSlot = this.targetSlot;

      if (r.ok) {
        this.writeMsg = `已写入 C${this.targetSlot} · ${r.writtenCount} 项`;
        promptAction.showToast({ message: `已写入 C${this.targetSlot}`, duration: 2000 });

        const fresh = await s.readSlot(this.targetSlot);
        const next = this.slots.slice();
        const idx = this.targetSlot - 1;
        if (idx >= 0 && idx < next.length) next[idx] = fresh;
        this.slots = next;
        this.slotIndex = idx;
        this.recipeRows = buildRows(fresh.props);
        this.showImport = false;
      } else {
        let msg = r.error;
        if (r.failed.length > 0) msg += `：${r.failed.join('、')}`;
        if (r.mismatch.length > 0) msg += `：${r.mismatch.join('、')}`;
        this.writeMsg = msg;
      }
    } catch (err) {
      this.writeMsg = '写入异常：' + this.errText(err);
    } finally {
      this.writing = false;
    }
  }

  private async doRestore(): Promise<void> {
    const s = this.session;
    if (s === null || this.writing) return;
    if (this.lastBackup.length === 0) return;
    this.writing = true;
    try {
      const ok = await s.restoreSlot(this.lastBackupSlot, this.lastBackup, this.lastBackupName);
      promptAction.showToast({ message: ok ? `C${this.lastBackupSlot} 已还原` : '还原部分失败' });
      const fresh = await s.readSlot(this.lastBackupSlot);
      const next = this.slots.slice();
      const idx = this.lastBackupSlot - 1;
      if (idx >= 0 && idx < next.length) next[idx] = fresh;
      this.slots = next;
      this.slotIndex = idx;
      this.recipeRows = buildRows(fresh.props);
      this.lastBackup = [];
    } catch (err) {
      promptAction.showToast({ message: '还原异常' });
    } finally {
      this.writing = false;
    }
  }

  private currentSlotName(): string {
    if (this.slotIndex < 0 || this.slotIndex >= this.slots.length) return '';
    const n = this.slots[this.slotIndex].name;
    return n.length > 0 ? n : '未命名';
  }

  @Builder
  recipeTopBar() {
    Row() {
      Column() {
        Text(this.camName.length > 0 ? this.camName : '相机')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.c().text)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('自定义设置 C1–C7')
          .fontSize(11)
          .fontColor(this.c().textDim)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('断开')
        .fontSize(12)
        .fontColor(this.c().text)
        .padding({ left: 15, right: 15, top: 7, bottom: 7 })
        .borderRadius(16)
        .backgroundColor(this.c().glassHi)
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
        .border({ width: 0.5, color: this.c().glassBorder })
        .onClick(() => {
          this.stage = 'connect';
          this.doDisconnect();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 16, top: this.topPad + 12, bottom: 10 })
  }

  @Builder
  slotChips() {
    Scroll() {
      Row() {
        ForEach(this.slots, (item: RecipeSlot, i: number) => {
          Column() {
            Text(`C${item.slot}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(i === this.slotIndex ? Color.White : this.c().text)
            Text(item.ok ? (item.name.length > 0 ? item.name : '未命名') : '读取失败')
              .fontSize(9)
              .fontColor(i === this.slotIndex ? 'rgba(255,255,255,0.82)' : this.c().textDim)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 3 })
          }
          .width(78)
          .padding({ top: 9, bottom: 9 })
          .borderRadius(14)
          .backgroundColor(i === this.slotIndex ? this.c().accent : this.c().glassHi)
          .backgroundBlurStyle(i === this.slotIndex
            ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
          .border({
            width: 0.5,
            color: i === this.slotIndex ? 'rgba(0,0,0,0)' : this.c().glassBorder
          })
          .margin({ right: 8 })
          .onClick(() => this.selectSlot(i))
        }, (item: RecipeSlot) => `${item.slot}`)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .padding({ left: 16, right: 16 })
  }

  @Builder
  recipeBody() {
    if (this.slots.length === 0) {
      Column() {
        Text(this.recipeError.length > 0 ? this.recipeError : '没有读到配方')
          .fontSize(13)
          .fontColor(this.c().textDim)
        Text('展开诊断日志可以看每一步的响应码')
          .fontSize(11)
          .fontColor(this.c().textDim)
          .opacity(0.7)
          .margin({ top: 6 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (!this.currentSlotOk()) {
      Column() {
        Text('C' + this.slots[this.slotIndex].slot + ' 读不出来')
          .fontSize(13)
          .fontColor(this.c().textDim)
        Text('相机可能不允许切换自定义设置')
          .fontSize(11)
          .fontColor(this.c().textDim)
          .opacity(0.7)
          .margin({ top: 6 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      List() {
        ForEach(this.recipeRows, (r: RecipeRow) => {
          ListItem() {
            Row() {
              Text(r.label)
                .fontSize(12.5)
                .fontColor(this.c().textDim)
              Blank()
              Text(r.value)
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.c().text)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
                .textAlign(TextAlign.End)
                .margin({ left: 16 })
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 13, bottom: 13 })
          }
        }, (r: RecipeRow) => r.label)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .divider({ strokeWidth: 0.5, color: this.c().border, startMargin: 20, endMargin: 20 })
    }
  }

  @Builder
  recipeBar() {
    Row() {
      Row() {
        Text('导入')
          .fontSize(13)
          .fontColor(this.c().text)
          .padding({ left: 20, right: 20, top: 10, bottom: 10 })
          .borderRadius(20)
          .backgroundColor(this.c().glassHi)
          .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          .border({ width: 0.5, color: this.c().glassBorder })
          .onClick(() => this.openImport())

        Blank()

        Text(this.lastBackup.length > 0 ? `还原 C${this.lastBackupSlot}` : '还原')
          .fontSize(13)
          .fontColor(this.lastBackup.length > 0 ? this.c().text : this.c().textDim)
          .padding({ left: 20, right: 20, top: 10, bottom: 10 })
          .borderRadius(20)
          .backgroundColor(this.c().glassHi)
          .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          .border({ width: 0.5, color: this.c().glassBorder })
          .enabled(this.lastBackup.length > 0 && !this.writing)
          .onClick(() => this.doRestore())
      }
      .width('100%')
      .height(48)
      .padding({ left: 7, right: 7 })
      .backgroundColor(this.c().glass)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .borderRadius(24)
      .border({ width: 0.5, color: this.c().glassBorder })
    }
    .width('100%')
    .padding({ left: 18, right: 18 })
    .margin({ bottom: this.bottomPad + 12 })
  }

  @Builder
  slotPill(slot: number) {
    Text(`C${slot}`)
      .fontSize(11.5)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.targetSlot === slot ? Color.White : this.c().text)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.targetSlot === slot ? this.c().accent : this.c().glassHi)
      .border({ width: 0.5, color: this.c().glassBorder })
      .margin({ right: 6, bottom: 6 })
      .onClick(() => { this.targetSlot = slot; })
  }

  @Builder
  importSheet() {
    Column() {
      Text('粘贴配方文案')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.c().text)
        .width('100%')

      Text('识别「参数：值」格式，后面的风格描述会自动忽略')
        .fontSize(11)
        .fontColor(this.c().textDim)
        .width('100%')
        .margin({ top: 4 })

      TextArea({
        text: this.importText,
        placeholder: '胶片模拟：ETERNA BLEACH BYPASS\n白平衡：5200K  R+1 B+1\n色彩效果：关\n色彩：+1\n色调曲线：H-1.5  S-1\n动态范围：DR400'
      })
        .height(132)
        .fontSize(12)
        .backgroundColor(this.c().accentSoft)
        .borderRadius(14)
        .margin({ top: 12 })
        .onChange((v: string) => { this.importText = v; })

      Row() {
        Text('识别')
          .fontSize(12.5)
          .fontColor(Color.White)
          .padding({ left: 18, right: 18, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.c().accent)
          .onClick(() => this.doParse())

        Text(this.draftRows.length > 0
          ? `${this.draftName} · ${this.draftRows.length} 项`
          : '')
          .fontSize(11.5)
          .fontColor(this.c().textDim)
          .margin({ left: 12 })
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .margin({ top: 10 })

      if (this.draftRows.length > 0) {
        Scroll() {
          Column() {
            ForEach(this.draftRows, (r: RecipeRow) => {
              Row() {
                Text(r.label)
                  .fontSize(11.5)
                  .fontColor(this.c().textDim)
                Blank()
                Text(r.value)
                  .fontSize(11.5)
                  .fontColor(this.c().text)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ left: 12 })
              }
              .width('100%')
              .padding({ top: 5, bottom: 5 })
            }, (r: RecipeRow) => r.label)
          }
          .width('100%')
        }
        .height(this.draftRows.length >= 6 ? 162 : this.draftRows.length * 27)
        .width('100%')
        .margin({ top: 8 })
        .scrollBar(BarState.Off)
      }

      if (this.draftWarnings.length > 0) {
        Text(this.draftWarnings.join('；'))
          .fontSize(10.5)
          .fontColor(this.c().danger)
          .width('100%')
          .margin({ top: 6 })
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (this.writeMsg.length > 0) {
        Text(this.writeMsg)
          .fontSize(11)
          .fontColor(this.c().accent)
          .width('100%')
          .margin({ top: 6 })
          .maxLines(3)
      }

      Row() {
        Text('写入到')
          .fontSize(11.5)
          .fontColor(this.c().textDim)
          .margin({ right: 10 })
        ForEach([1, 2, 3, 4, 5, 6, 7], (n: number) => {
          this.slotPill(n)
        }, (n: number) => `${n}`)
      }
      .width('100%')
      .margin({ top: 12 })

      Text(this.writing ? '写入中…' : `覆盖写入 C${this.targetSlot}`)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 13, bottom: 13 })
        .borderRadius(22)
        .backgroundColor(this.draftProps.length > 0 && !this.writing
          ? this.c().accent : this.c().accentSoft)
        .margin({ top: 10, bottom: this.bottomPad + 8 })
        .onClick(() => this.doWrite())
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8 })
  }

  @Builder
  recipePage() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.recipeTopBar()
        this.slotChips()

        Row() {
          Text(this.currentSlotName())
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.c().text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Blank()
          Text(`${this.recipeRows.length} 项参数`)
            .fontSize(11)
            .fontColor(this.c().textDim)
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 6 })

        this.recipeBody()
      }
      .width('100%')
      .height('100%')
      .padding({ bottom: this.bottomPad + 72 })

      this.recipeBar()
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showImport, this.importSheet(), {
      detents: [SheetSize.LARGE],
      dragBar: true,
      showClose: false,
      blurStyle: BlurStyle.COMPONENT_THICK,
      backgroundColor: this.c().surfaceBlur,
      onDisappear: () => { this.showImport = false; }
    })
  }

  /* ================= 相册页 ================= */

  @Builder
  galleryTopBar() {
    Row() {
      Text(this.camName.length > 0 ? this.camName : '相机')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.c().text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      Text('断开')
        .fontSize(12)
        .fontColor(this.c().text)
        .padding({ left: 15, right: 15, top: 7, bottom: 7 })
        .borderRadius(16)
        .backgroundColor(this.c().glassHi)
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
        .border({ width: 0.5, color: this.c().glassBorder })
        .onClick(() => {
          this.stage = 'connect';
          this.doDisconnect();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 16, top: this.topPad + 12, bottom: 12 })
  }

  @Builder
  galleryList() {
    if (this.viewItems.length === 0) {
      Column() {
        Text('没有符合条件的文件')
          .fontSize(13)
          .fontColor(this.c().textDim)
        Text('试试调整筛选条件')
          .fontSize(11.5)
          .fontColor(this.c().textDim)
          .opacity(0.7)
          .margin({ top: 6 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      List({ space: 8, scroller: this.gridScroller }) {
        ForEach(this.viewItems, (it: PhotoItem) => {
          ListItem() {
            PhotoCell({
              item: it,
              onToggle: (h: number) => this.toggleByHandle(h),
              onPreview: (h: number) => this.openPreviewByHandle(h)
            })
          }
        }, (it: PhotoItem) => `${it.handle}`)
      }
      .lanes(3)
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 12, right: 12, bottom: 10 })
      .contentEndOffset(this.bottomPad + 76)
      .scrollBar(BarState.Off)
      .onScroll((offset: number, state: ScrollState) => {
        const delta = offset - this.lastOffset;
        this.lastOffset = offset;
        if (this.selectedCount > 0) return;
        if (delta > 3) this.setBarHidden(true);
        else if (delta < -3) this.setBarHidden(false);
      })
      .onScrollIndex((first: number, last: number) => {
        this.loadThumbsInRange(first, last);
      })
    }
  }

  @Builder
  floatingBar() {
    // 外层只负责左右留白：给 width('100%') 的元素直接加左右 margin 会超出屏幕
    Row() {
      Row() {
        Text('筛选')
          .fontSize(12.5)
          .fontColor(this.c().text)
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.c().glassHi)
          .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          .border({ width: 0.5, color: this.c().glassBorder })
          .onClick(() => { this.showFilter = true; })

        Text(this.selectedCount > 0
          ? `已选择 ${this.selectedCount} 张，${this.fmtSize(this.selectedSize)}`
          : '')
          .fontSize(11.5)
          .fontColor(this.c().textDim)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .padding({ left: 6, right: 6 })

        // 安全控件：点它才拿得到相册的临时写入授权
        SaveButton({
          icon: SaveIconStyle.FULL_FILLED,
          text: SaveDescription.SAVE,
          buttonType: ButtonType.Capsule
        })
          .fontSize(12.5)
          .fontColor(Color.White)
          .backgroundColor(this.selectedCount > 0 ? this.c().accent : this.c().textDim)
          .width(84)
          .height(34)
          .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
            if (result !== SaveButtonOnClickResult.SUCCESS) {
              promptAction.showToast({ message: '未获得相册写入授权' });
              return;
            }
            if (this.selectedCount === 0) {
              promptAction.showToast({ message: '还没有选择文件' });
              return;
            }
            this.startExport();
          })
      }
      .width('100%')
      .height(48)
      .padding({ left: 7, right: 7 })
      .backgroundColor(this.c().glass)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .borderRadius(24)
      .border({ width: 0.5, color: this.c().glassBorder })
    }
    .width('100%')
    .padding({ left: 18, right: 18 })
    .margin({ bottom: this.bottomPad + 12 })
    .translate({ y: this.barHidden ? 140 : 0 })
    .opacity(this.barHidden ? 0 : 1)
    .animation({ duration: 220, curve: Curve.FastOutSlowIn })
  }

  @Builder
  chip(label: string, active: boolean, onTap: () => void) {
    Text(label)
      .fontSize(12.5)
      .fontColor(active ? Color.White : this.c().text)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(16)
      .backgroundColor(active ? this.c().accent : this.c().accentSoft)
      .margin({ right: 8, bottom: 8 })
      .onClick(onTap)
  }

  @Builder
  filterSheet() {
    Column() {
      Text('类型').fontSize(11.5).fontColor(this.c().textDim).margin({ bottom: 8 })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(TYPE_OPTIONS, (label: string, i: number) => {
          this.chip(label, i === this.typeIndex, () => {
            this.typeIndex = i;
            this.applyView();
          })
        }, (label: string) => label)
      }
      .width('100%')

      Text('日期').fontSize(11.5).fontColor(this.c().textDim).margin({ top: 6, bottom: 8 })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(DATE_OPTIONS, (label: string, i: number) => {
          this.chip(label, i === this.dateIndex, () => {
            this.dateIndex = i;
            this.applyView();
          })
        }, (label: string) => label)
      }
      .width('100%')

      Text('排序').fontSize(11.5).fontColor(this.c().textDim).margin({ top: 6, bottom: 8 })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(SORT_OPTIONS, (label: string, i: number) => {
          this.chip(label, i === this.sortIndex, () => {
            this.sortIndex = i;
            this.applyView();
          })
        }, (label: string) => label)
      }
      .width('100%')

      Row() {
        Text('全选')
          .fontSize(12.5)
          .fontColor(this.c().text)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 11, bottom: 11 })
          .borderRadius(20)
          .backgroundColor(this.c().accentSoft)
          .onClick(() => this.selectAll())

        Text('清除')
          .fontSize(12.5)
          .fontColor(this.c().text)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 11, bottom: 11 })
          .borderRadius(20)
          .backgroundColor(this.c().accentSoft)
          .margin({ left: 10 })
          .onClick(() => this.clearAll())
      }
      .width('100%')
      .margin({ top: 14 })

      Text('完成')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 13, bottom: 13 })
        .borderRadius(24)
        .backgroundColor(this.c().accent)
        .margin({ top: 14, bottom: this.bottomPad + 10 })
        .onClick(() => { this.showFilter = false; })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 16 })
  }

  @Builder
  galleryPage() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.galleryTopBar()
        this.galleryList()
      }
      .width('100%')
      .height('100%')

      if (!this.barGone) {
        this.floatingBar()
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showFilter, this.filterSheet(), {
      detents: [SheetSize.FIT_CONTENT],
      dragBar: true,
      showClose: false,
      blurStyle: BlurStyle.COMPONENT_THICK,
      backgroundColor: this.c().surfaceBlur,
      onDisappear: () => { this.showFilter = false; }
    })
  }

  /* ================= 预览层 ================= */

  @Builder
  previewLayer() {
    Column() {
      Row() {
        Text(`${this.previewIndex + 1} / ${this.viewItems.length}`)
          .fontSize(12)
          .fontColor(this.c().textDim)

        Blank()

        Text(this.previewSelected ? '✓ 已选中' : '加入下载')
          .fontSize(12)
          .fontColor(this.previewSelected ? Color.White : this.c().text)
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(18)
          .backgroundColor(this.previewSelected ? this.c().accent : this.c().accentSoft)
          .onClick(() => this.togglePreviewSelect())

        Text('×')
          .fontSize(26)
          .fontColor(this.c().text)
          .width(38).height(34)
          .textAlign(TextAlign.Center)
          .margin({ left: 6 })
          .onClick(() => this.closePreview())
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad + 10, bottom: 8 })

      Stack() {
        if (this.previewImage !== null) {
          Image(this.safePreview())
            .objectFit(ImageFit.Contain)
            .width('100%')
            .height('100%')
        }
        if (this.previewNote.length > 0) {
          Text(this.previewNote)
            .fontSize(12)
            .fontColor(Color.White)
            .backgroundColor('rgba(0,0,0,0.66)')
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(16)
            .position({ x: '50%', y: '84%' })
        }
      }
      .layoutWeight(1)
      .width('100%')
      .gesture(
        SwipeGesture({ direction: SwipeDirection.Horizontal })
          .onAction((event: GestureEvent) => {
            if (event.angle > 90 && event.angle < 270) this.previewStep(1);
            else this.previewStep(-1);
          })
      )

      List({ space: 6, scroller: this.stripScroller }) {
        ForEach(this.stripItems(), (it: PhotoItem) => {
          ListItem() {
            Stack({ alignContent: Alignment.TopEnd }) {
              if (it.thumb !== null) {
                Image(this.pmOf(it))
                  .width('100%').height('100%')
                  .objectFit(ImageFit.Cover)
              } else {
                Text(this.labelOf(it)).fontSize(9).fontColor(this.c().textDim)
              }
              if (it.selected) {
                Text('')
                  .width(10).height(10)
                  .borderRadius(5)
                  .backgroundColor(this.c().accent)
                  .border({ width: 1, color: Color.White })
                  .margin(3)
              }
            }
            .width(60).height(45)
            .backgroundColor(this.c().bgAlt)
            .borderRadius(6)
            .clip(true)
            .border({
              width: it.handle === this.currentHandle() ? 2 : 1,
              color: it.handle === this.currentHandle() ? this.c().accent : this.c().border,
              radius: 6
            })
            .onClick(() => this.openPreviewByHandle(it.handle))
          }
        }, (it: PhotoItem) => `${it.handle}_${it.selected ? 1 : 0}`)
      }
      .listDirection(Axis.Horizontal)
      .height(58)
      .width('100%')
      .padding({ left: 12, right: 12 })
      .scrollBar(BarState.Off)
      .margin({ top: 6 })

      Row() {
        Text('上一张')
          .fontSize(12)
          .fontColor(this.c().text)
          .padding({ left: 18, right: 18, top: 9, bottom: 9 })
          .borderRadius(18)
          .backgroundColor(this.c().accentSoft)
          .opacity(this.previewIndex > 0 ? 1 : 0.4)
          .onClick(() => this.previewStep(-1))

        Text(this.previewIndex >= 0 && this.previewIndex < this.viewItems.length
          ? this.viewItems[this.previewIndex].filename : '')
          .fontSize(11)
          .fontColor(this.c().textDim)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: 10, right: 10 })

        Text('下一张')
          .fontSize(12)
          .fontColor(this.c().text)
          .padding({ left: 18, right: 18, top: 9, bottom: 9 })
          .borderRadius(18)
          .backgroundColor(this.c().accentSoft)
          .opacity(this.previewIndex < this.viewItems.length - 1 ? 1 : 0.4)
          .onClick(() => this.previewStep(1))
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: this.bottomPad + 14 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.c().bg)
  }

  /* ================= 导出层 ================= */

  @Builder
  exportLayer() {
    Stack({ alignContent: Alignment.Center }) {
      // 全屏模糊遮罩，压住相册但不切走页面
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.isDark ? 'rgba(0,0,0,0.26)' : 'rgba(12,18,34,0.10)')
        .backgroundBlurStyle(BlurStyle.BACKGROUND_REGULAR)

      Column() {
        Row() {
          Text('正在导出')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.c().text)
          Blank()
          Text(`${this.exportDone} / ${this.exportTotal}`)
            .fontSize(12)
            .fontColor(this.c().textDim)
        }
        .width('100%')

        Progress({ value: this.exportPct, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(6)
          .color(this.c().accent)
          .backgroundColor(this.c().accentSoft)
          .borderRadius(3)
          .margin({ top: 14 })

        Row() {
          Text(`${this.fmtSize(this.exportBytes)} / ${this.fmtSize(this.exportBytesTotal)}`)
            .fontSize(11.5)
            .fontColor(this.c().textDim)
          Blank()
          Text(this.exportSpeed > 0 ? `${this.fmtSize(this.exportSpeed)}/s` : '—')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.c().accent)
        }
        .width('100%')
        .margin({ top: 10 })

        Text(this.exportName)
          .fontSize(11)
          .fontColor(this.c().textDim)
          .opacity(0.75)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 8 })
      }
      .width('78%')
      .padding({ left: 20, right: 20, top: 18, bottom: 18 })
      .backgroundColor(this.c().glass)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .borderRadius(24)
      .border({ width: 0.5, color: this.c().glassBorder })
    }
    .width('100%')
    .height('100%')
  }

  /* ================= 根 ================= */

  build() {
    Stack() {
      this.backgroundLayer()

      if (this.stage === 'connect') {
        this.connectPage()
      } else if (this.stage === 'loading') {
        this.loadingPage()
      } else if (this.stage === 'recipe') {
        this.recipePage()
      } else {
        this.galleryPage()
      }

      if (this.previewIndex >= 0) {
        this.previewLayer()
      }

      if (this.exporting) {
        this.exportLayer()
      }
    }
    .width('100%')
    .height('100%')
  }
}
