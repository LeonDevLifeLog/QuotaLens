import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { savedUri } from './Grant';

const DEFAULT_LOGIN = 'file://docs/storage/Users/currentUser/.codex/auth.json';

export async function pickLogin(ctx: common.UIAbilityContext, manual: boolean): Promise<string> {
  try {
    const options = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.maxSelectNumber = 1;
    let target = '';
    if (manual) {
      options.fileSuffixFilters = ['.json'];
    } else {
      target = savedUri(ctx) || DEFAULT_LOGIN;
      options.authMode = true;
      options.defaultFilePathUri = target;
    }

    const uris = await new picker.DocumentViewPicker(ctx).select(options);
    if (uris === undefined || uris === null) return '';
    if (!Array.isArray(uris) || uris.length > 1) throw new Error('picker');
    if (uris.length === 0 || uris[0] === '') return '';

    const uri = uris[0];
    if (typeof uri !== 'string' || !uri.startsWith('file://docs/') || uri.includes('?') || uri.includes('#')) {
      throw new Error('picker');
    }
    // Compare without decoding escaped separators or rewriting the system grant URI.
    const decoded = decodeURI(uri);
    if (!decoded.endsWith('/auth.json') || (!manual && decoded !== decodeURI(target))) {
      throw new Error('picker');
    }
    return uri;
  } catch {
    throw new Error('picker');
  }
}
