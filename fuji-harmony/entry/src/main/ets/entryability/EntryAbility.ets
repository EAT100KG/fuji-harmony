import {
  AbilityConstant, UIAbility, Want, ConfigurationConstant, Configuration, EnvironmentCallback
} from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG: string = 'FujiTransfer';

/** 主窗口，主题变化时要同步状态栏文字颜色 */
let mainWin: window.Window | null = null;

function applySystemBar(dark: boolean): void {
  if (mainWin === null) return;
  const props: window.SystemBarProperties = {
    statusBarColor: '#00000000',
    statusBarContentColor: dark ? '#FFFFFF' : '#1A1A1F',
    navigationBarColor: '#00000000',
    navigationBarContentColor: dark ? '#FFFFFF' : '#1A1A1F'
  };
  mainWin.setWindowSystemBarProperties(props).catch((e: BusinessError) => {
    hilog.error(0x0000, TAG, 'setWindowSystemBarProperties failed: %{public}s', JSON.stringify(e));
  });
}

/** 系统深/浅色切换时同步到 AppStorage，页面用 @StorageProp 响应 */
class ThemeEnvCallback extends EnvironmentCallback {
  onConfigurationUpdated(config: Configuration): void {
    const dark = config.colorMode !== ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    AppStorage.setOrCreate<boolean>('isDark', dark);
    applySystemBar(dark);
    hilog.info(0x0000, TAG, 'colorMode changed → dark=%{public}s', `${dark}`);
  }

  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {
    hilog.info(0x0000, TAG, 'memoryLevel=%{public}d', level);
  }
}

export default class EntryAbility extends UIAbility {
  private isDarkNow(): boolean {
    try {
      const cfg = this.context.resourceManager.getConfigurationSync();
      return cfg.colorMode !== resourceManager.ColorMode.LIGHT;
    } catch (e) {
      return true;
    }
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, '%{public}s', 'Ability onCreate');

    // 初始配色：读系统当前模式
    AppStorage.setOrCreate<boolean>('isDark', this.isDarkNow());

    // 用户在设置里切换深/浅色、或定时切换时同步
    this.context.getApplicationContext().on('environment', new ThemeEnvCallback());
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
    });

    // 沉浸式：内容延伸到状态栏和导航条下方，页面按安全区自己加 padding
    windowStage.getMainWindow().then((win: window.Window) => {
      mainWin = win;

      win.setWindowLayoutFullScreen(true).catch((e: BusinessError) => {
        hilog.error(0x0000, TAG, 'setWindowLayoutFullScreen failed: %{public}s', JSON.stringify(e));
      });

      applySystemBar(this.isDarkNow());

      // 把安全区高度（px）存起来，页面里转成 vp 用
      const sysArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      AppStorage.setOrCreate<number>('topSafePx', sysArea.topRect.height);

      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      AppStorage.setOrCreate<number>('bottomSafePx', navArea.bottomRect.height);

      hilog.info(0x0000, TAG, 'safe area top=%{public}d bottom=%{public}d',
        sysArea.topRect.height, navArea.bottomRect.height);
    }).catch((e: BusinessError) => {
      hilog.error(0x0000, TAG, 'getMainWindow failed: %{public}s', JSON.stringify(e));
    });
  }

  onWindowStageDestroy(): void {
    mainWin = null;
    hilog.info(0x0000, TAG, '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'Ability onBackground');
  }
}
