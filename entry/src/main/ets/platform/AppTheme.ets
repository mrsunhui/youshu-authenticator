import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export const APPEARANCE_STORAGE_KEY = 'youshu.appearance';
const PREFERENCES_NAME = 'youshu_appearance';
const COLOR_MODE_KEY = 'color_mode';

function applyColorMode(context: common.Context, mode: ConfigurationConstant.ColorMode): void {
  context.getApplicationContext().setColorMode(mode);
  AppStorage.setOrCreate(APPEARANCE_STORAGE_KEY, mode);
}

export async function restoreColorMode(context: common.Context): Promise<void> {
  const store = await preferences.getPreferences(context, PREFERENCES_NAME);
  const stored = await store.get(COLOR_MODE_KEY, ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
  const saved = stored as ConfigurationConstant.ColorMode;
  if (saved === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT ||
    saved === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
    applyColorMode(context, saved);
  }
}

export async function persistColorMode(context: common.Context, mode: ConfigurationConstant.ColorMode): Promise<void> {
  const store = await preferences.getPreferences(context, PREFERENCES_NAME);
  await store.put(COLOR_MODE_KEY, mode);
  await store.flush();
  applyColorMode(context, mode);
}
