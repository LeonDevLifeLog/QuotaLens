import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo, fileShare } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { Reading } from './Quota';
import { queryUsage, validLogin } from './Usage';

const PREFIX = 'file://docs/';
const MAX_BYTES = 64 * 1024;
// Only the picker UI changes the policy. Cards are read-only consumers.
let changing = false;

function eligible(uri: string): boolean {
  if (!uri.startsWith(PREFIX) || uri.length > 4096) return false;
  try {
    const parts = uri.substring(PREFIX.length).split('/');
    const forbidden = new RegExp('[\\x00-\\x1f\\x7f/\\\\?#%]');
    for (let i = 0; i < parts.length; i++) {
      const part = decodeURIComponent(parts[i]);
      if (!part || part === '.' || part === '..' || forbidden.test(part)) return false;
      if (i === parts.length - 1 && part !== 'auth.json') return false;
    }
    return true;
  } catch {
    return false;
  }
}

interface GrantRecord {
  uri: string;
  id: string;
}

function storage(ctx: common.Context): preferences.Preferences {
  try {
    const app = ctx.getApplicationContext?.() ?? ctx;
    return preferences.getPreferencesSync(app, { name: 'quotaGrant', storageType: preferences.StorageType.GSKV });
  } catch {
    throw new Error('storage');
  }
}

// A bare URI (including legacy data) is recovery-only. Publish URI and generation
// in one GSKV write only after the OS has confirmed persistence.
function record(ctx: common.Context, requireSupport: boolean = false): GrantRecord {
  try {
    const supported = preferences.isStorageTypeSupported(preferences.StorageType.GSKV);
    if (supported === false && !requireSupport) return { uri: '', id: '' };
    if (supported !== true) throw new Error('storage');
    const value = storage(ctx).getSync('uri', '');
    if (typeof value !== 'string') throw new Error('storage');
    if (!value || eligible(value)) return { uri: value, id: '' };
    const saved = JSON.parse(value) as GrantRecord;
    if (typeof saved.uri !== 'string' || !eligible(saved.uri) || typeof saved.id !== 'string' || !saved.id) {
      throw new Error('storage');
    }
    return saved;
  } catch {
    throw new Error('storage');
  }
}

export function savedUri(ctx: common.Context): string {
  return record(ctx).uri;
}

export function grantId(ctx: common.Context): string {
  return record(ctx).id;
}

function matches(ctx: common.Context, uri: string, id: string): boolean {
  if (changing || !id) return false;
  const current = record(ctx);
  return current.uri === uri && current.id === id;
}

function policy(uri: string): fileShare.PolicyInfo {
  return { uri: uri, operationMode: fileShare.OperationMode.READ_MODE };
}

async function persisted(uri: string): Promise<boolean> {
  try {
    const state = await fileShare.checkPersistentPermission([policy(uri)]);
    if (state.length !== 1 || typeof state[0] !== 'boolean') throw new Error('grant');
    return state[0];
  } catch {
    throw new Error('grant');
  }
}

async function readLogin(uri: string): Promise<string> {
  try {
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = await fileIo.stat(file.fd);
      // Structural failures are not transient. Never retry a directory or an oversized file.
      if (!stat.isFile() || stat.size < 1 || stat.size > MAX_BYTES) return '';
      const bytes = new ArrayBuffer(stat.size + 1);
      const count = await fileIo.read(file.fd, bytes);
      if (count !== stat.size) throw new Error('file');
      return util.TextDecoder.create().decodeToString(new Uint8Array(bytes, 0, count));
    } finally {
      await fileIo.close(file);
    }
  } catch {
    throw new Error('file');
  }
}

// Never drop the recovery URI unless the system confirms absence of the policy.
async function removeGrant(ctx: common.Context, uri: string): Promise<string> {
  try {
    if (await persisted(uri)) {
      await fileShare.revokePermission([policy(uri)]);
      if (await persisted(uri)) return 'grant';
    }
  } catch {
    return 'grant';
  }
  try {
    const current = record(ctx, true);
    if (current.uri === uri && !current.id) storage(ctx).putSync('uri', '');
    return '';
  } catch {
    return 'storage';
  }
}

export async function grant(ctx: common.Context, uri: string): Promise<string> {
  if (!eligible(uri)) return 'file';
  if (changing) return 'grant';
  changing = true;
  let phase = 'storage';
  try {
    const previous = record(ctx, true);
    // Both inputs passed eligible() (stored URIs via record). Decode only for
    // explicit picker target comparison, never for OS policy or record identity.
    const target = decodeURI(uri);
    if (previous.uri && decodeURI(previous.uri) !== target) return 'replace';
    phase = 'file';
    const text = await readLogin(uri);
    if (!text) return 'file';
    phase = 'format';
    if (!validLogin(text)) return 'format';
    phase = 'grant';
    if (!canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')) return 'grant';
    const id = util.generateRandomUUID(true);
    if (!id || id === previous.id) return 'grant';
    // Only an explicit selection may renew a legacy/recovery record. If the OS
    // already holds the policy, rotate in one write without a recovery-only gap.
    const reuse = previous.uri !== '' && await persisted(previous.uri);
    phase = 'storage';
    const current = record(ctx, true);
    if (current.uri && decodeURI(current.uri) !== target) return 'replace';
    if (current.uri !== previous.uri || current.id !== previous.id) return 'grant';
    const store = storage(ctx);
    if (!reuse) {
      store.putSync('uri', uri);
      phase = 'grant';
      try {
        await fileShare.persistPermission([policy(uri)]);
      } catch {
        // The OS may have committed despite the error. Only the check below
        // decides; an unknown result leaves the recovery URI without an id.
      }
      const confirmed = await persisted(uri);
      phase = 'storage';
      const pending = record(ctx, true);
      if (pending.uri !== uri || pending.id) return 'grant';
      if (!confirmed) {
        if (!previous.uri) store.putSync('uri', '');
        return 'grant';
      }
    }
    const active: GrantRecord = { uri: reuse ? previous.uri : uri, id: id };
    store.putSync('uri', JSON.stringify(active));
    return '';
  } catch {
    return phase;
  } finally {
    changing = false;
  }
}

export async function revoke(ctx: common.Context): Promise<void> {
  if (changing) throw new Error('grant');
  changing = true;
  try {
    const current = record(ctx);
    if (!current.uri) return;
    // Invalidate outstanding reads before waiting for system revocation.
    if (current.id) {
      try {
        storage(ctx).putSync('uri', current.uri);
      } catch {
        throw new Error('storage');
      }
    }
    const failure = await removeGrant(ctx, current.uri);
    if (failure) throw new Error(failure);
  } finally {
    changing = false;
  }
}

export async function queryGranted(ctx: common.Context, uri: string, id: string): Promise<Reading> {
  if (!id) return new Reading('grant');
  if (!eligible(uri)) return new Reading('file');
  let phase = 'storage';
  try {
    let text = '';
    for (let attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await new Promise<void>(resolve => setTimeout(resolve, 100));
      if (!matches(ctx, uri, id)) return new Reading('grant');
      phase = 'grant';
      if (!await persisted(uri)) return new Reading('grant');
      phase = 'storage';
      if (!matches(ctx, uri, id)) return new Reading('grant');
      try {
        await fileShare.activatePermission([policy(uri)]);
      } catch {
        continue;
      }
      if (!matches(ctx, uri, id)) return new Reading('grant');
      try {
        text = await readLogin(uri);
      } catch {
        // A replacement can invalidate an open descriptor or cause a short read.
        continue;
      }
      if (!text) return new Reading('file');
      break;
    }
    // Recheck even on exhaustion: revocation is not a transient access error.
    // Keep the network call strictly outside the local retry loop.
    if (!matches(ctx, uri, id)) return new Reading('grant');
    phase = 'grant';
    if (!await persisted(uri)) return new Reading('grant');
    phase = 'storage';
    if (!matches(ctx, uri, id)) return new Reading('grant');
    if (!text) return new Reading('access');
    phase = 'upstream';
    const result = await queryUsage(text);
    phase = 'storage';
    return matches(ctx, uri, id) ? result : new Reading('grant');
  } catch {
    return new Reading(phase);
  }
}
