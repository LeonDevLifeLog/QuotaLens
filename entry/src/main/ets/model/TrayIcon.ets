import { common } from '@kit.AbilityKit';
import { emitter } from '@kit.BasicServicesKit';
import { statusBarManager } from '@kit.DeskTopExtensionKit';
import { image } from '@kit.ImageKit';

const OPEN = 'quota.open';
const REFRESH = 'quota.refresh';

async function decode(ctx: common.UIAbilityContext, name: string): Promise<image.PixelMap> {
  let bytes: Uint8Array;
  try {
    bytes = await ctx.resourceManager.getRawFileContent(name);
  } catch {
    throw new Error('Status bar icon read failed');
  }
  const source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
  try {
    return await source.createPixelMap({
      desiredSize: { width: 24, height: 24 },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888
    });
  } finally {
    try { await source.release(); } catch {}
  }
}

async function release(map?: image.PixelMap): Promise<void> {
  try { await map?.release(); } catch {}
}

// Listeners live with the app icon, not the UIAbility that installed it.
class Binding {
  open?: () => void;
  refresh?: () => void;

  iconClick = (event: emitter.EventData): void => {
    if (event.data?.['iconClickType'] === 'leftClick') this.open?.();
  };

  menuClick = (event: emitter.EventData): void => {
    const code = event.data?.['menuCode'] as string | undefined;
    if (code === OPEN) this.open?.();
    if (code === REFRESH) this.refresh?.();
  };

  detach(): void {
    this.open = undefined;
    this.refresh = undefined;
    try { statusBarManager.off('statusBarIconClick', this.iconClick); } catch {}
    try { statusBarManager.off('rightMenuClick', this.menuClick); } catch {}
  }
}

let active: Binding | undefined;
let pending: Promise<void> = Promise.resolve();

// The SDK accepts only one icon per app. Serialize through the native completion callbacks.
function enqueue(operation: () => Promise<void>, message: string): Promise<void> {
  const result = pending.then(operation).catch(() => { throw new Error(message); });
  pending = result.catch(() => {});
  return result;
}

async function install(ctx: common.UIAbilityContext): Promise<Binding> {
  let supported: boolean;
  try {
    supported = canIUse('SystemCapability.PCService.StatusBarManager') &&
      await statusBarManager.isStatusBarCapabilitySupported(ctx);
  } catch {
    throw new Error('Status bar capability check failed');
  }
  if (!supported) {
    throw new Error('Status bar unavailable');
  }
  const binding = new Binding();
  const white = await decode(ctx, 'tray_white.svg');
  let black: image.PixelMap | undefined;
  try {
    black = await decode(ctx, 'tray_black.svg');
    let appName: string;
    let openTitle: string;
    try {
      appName = ctx.resourceManager.getStringSync($r('app.string.app_name').id);
      openTitle = ctx.resourceManager.getStringSync($r('app.string.open_main_window').id);
    } catch {
      throw new Error('Status bar string resource read failed');
    }
    const item: statusBarManager.StatusBarItem = {
      icons: { white, black },
      hoverTips: appName,
      quickOperation: { title: appName, height: 24, abilityName: '' },
      statusBarGroupMenu: [[
        { title: openTitle, menuCode: OPEN, menuAction: { abilityName: '', notifyOnly: true } },
        { title: '刷新额度', menuCode: REFRESH, menuAction: { abilityName: '', notifyOnly: true } }
      ]]
    };
    try {
      statusBarManager.on('statusBarIconClick', binding.iconClick);
      statusBarManager.on('rightMenuClick', binding.menuClick);
      await new Promise<void>((resolve, reject) => {
        statusBarManager.addToStatusBar(ctx, item, err => {
          if (err) reject(err);
          else resolve();
        });
      });
    } catch {
      binding.detach();
      throw new Error('Status bar registration failed');
    }
    return binding;
  } finally {
    await release(white);
    await release(black);
  }
}

export function addTrayIcon(ctx: common.UIAbilityContext, onOpen: () => void, onRefresh: () => void): Promise<void> {
  return enqueue(async () => {
    const binding = active ?? await install(ctx);
    binding.open = onOpen;
    binding.refresh = onRefresh;
    active = binding;
  }, '添加状态栏图标失败');
}

export function removeTrayIcon(ctx: common.UIAbilityContext): Promise<void> {
  return enqueue(async () => {
    const binding = active;
    if (!binding) return;
    // A background removal can fail. Keep the icon usable until a foreground retry succeeds.
    await new Promise<void>((resolve, reject) => {
      statusBarManager.removeFromStatusBar(ctx, err => {
        if (err) reject(err);
        else resolve();
      });
    });
    active = undefined;
    binding.detach();
  }, '移除状态栏图标失败');
}
