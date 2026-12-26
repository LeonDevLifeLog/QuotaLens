import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

const STORE = 'quotaRefresh';
const KEY = 'refreshSeconds';
const DEFAULT_SECONDS = 60;

function valid(seconds: number): boolean {
  return seconds === 0 || seconds === 30 || seconds === 60 || seconds === 300 || seconds === 900;
}

// Older CLI-only devices use XML. Don't evict this process's cache during a flush.
let flushing: number = -1;

function openRefresh(ctx: common.Context, gskv: boolean): preferences.Preferences {
  try {
    if (gskv) {
      return preferences.getPreferencesSync(ctx, { name: STORE, storageType: preferences.StorageType.GSKV });
    }
    // The FormExtension may have cached an older copy of the XML file.
    preferences.removePreferencesFromCacheSync(ctx, STORE);
    return preferences.getPreferencesSync(ctx, { name: STORE });
  } catch {
    throw new Error('storage');
  }
}

function readSeconds(store: preferences.Preferences): number {
  try {
    const seconds = store.getSync(KEY, DEFAULT_SECONDS);
    return typeof seconds === 'number' && valid(seconds) ? seconds : DEFAULT_SECONDS;
  } catch {
    throw new Error('storage');
  }
}

export function refreshSeconds(ctx: common.Context): number {
  if (flushing >= 0) return flushing;
  try {
    return readSeconds(openRefresh(ctx, preferences.isStorageTypeSupported(preferences.StorageType.GSKV)));
  } catch {
    // Never start a background query if manual mode cannot be ruled out.
    return 0;
  }
}

export async function saveSeconds(ctx: common.Context, seconds: number): Promise<void> {
  if (!valid(seconds)) throw new Error('invalid refresh interval');
  try {
    const gskv = preferences.isStorageTypeSupported(preferences.StorageType.GSKV);
    const store = openRefresh(ctx, gskv);
    if (gskv) {
      // GSKV persists each synchronous write; flush is XML-only.
      store.putSync(KEY, seconds);
      return;
    }
    flushing = readSeconds(store);
    try {
      store.putSync(KEY, seconds);
      await store.flush();
    } catch {
      store.putSync(KEY, flushing);
      throw new Error('storage');
    } finally {
      flushing = -1;
    }
  } catch {
    throw new Error('cannot save refresh interval');
  }
}
