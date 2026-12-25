import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export async function resizePanel(win: window.Window, compact: boolean): Promise<void> {
  try {
    const ui = win.getUIContext();
    const w = Math.round(ui.vp2px(338));
    const h = Math.round(ui.vp2px(compact ? 56 : 218));
    try {
      await win.setWindowLimits({ minWidth: w, maxWidth: w, minHeight: h, maxHeight: h });
    } catch {
      // Try the system's default size limits instead.
    }
    await win.resize(w, h);
    AppStorage.setOrCreate('sizeError', false);
  } catch {
    throw new Error('resize failed');
  }
}

export default class FloatAbility extends UIAbility {
  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    AppStorage.setOrCreate('pinned', false);
    try {
      await stage.loadContent('pages/Floating');
      const win = stage.getMainWindowSync();
      try {
        win.setWindowDecorVisible(false);
        win.setWindowTitleButtonVisible(false, false, false);
      } catch {
        // Remain usable with native controls if window decorations are mandatory.
      }
      try {
        await resizePanel(win, false);
      } catch {
        AppStorage.setOrCreate('sizeError', true);
      }
      await win.setWindowTopmost(true);
      AppStorage.setOrCreate('pinned', true);
    } catch {
      AppStorage.setOrCreate('pinned', false);
    }
  }
}
