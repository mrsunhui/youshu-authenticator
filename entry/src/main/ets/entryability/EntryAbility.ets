import { Configuration, UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { APPEARANCE_STORAGE_KEY, restoreColorMode } from '../platform/AppTheme';

export default class EntryAbility extends UIAbility {
  onConfigurationUpdate(config: Configuration): void {
    if (config.colorMode !== undefined) {
      AppStorage.setOrCreate(APPEARANCE_STORAGE_KEY, config.colorMode);
    }
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    this.onConfigurationUpdate(this.context.config);
    try {
      await restoreColorMode(this.context);
    } catch (_) {
      hilog.warn(0x0000, 'YoushuAuth', 'Saved appearance could not be restored');
    }

    try {
      const mainWindow = await windowStage.getMainWindow();
      await mainWindow.setWindowPrivacyMode(true);
    } catch (_) {
      hilog.warn(0x0000, 'YoushuAuth', 'Window privacy mode could not be enabled');
    }

    try {
      await windowStage.loadContent('pages/Index');
    } catch (_) {
      hilog.error(0x0000, 'YoushuAuth', 'Main page could not be loaded');
    }
  }
}
