import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { QuotaPeriod, Reading } from './Quota';

const RESPONSE_LIMIT = 256 * 1024;

interface Tokens {
  access_token: string;
  account_id: string;
}

interface Login {
  auth_mode?: string;
  tokens?: Tokens;
}

// Codex rust-v0.179.0 login/src/auth/manager.rs:690-725, backend-client/src/client.rs:1356-1380.
function credentials(text: string): Tokens | undefined {
  if (typeof text !== 'string' || text.length > 1024 * 1024) return undefined;
  try {
    const login = JSON.parse(text) as Login;
    if (!login || (login.auth_mode !== undefined && login.auth_mode !== 'chatgpt')) return undefined;
    const tokens = login.tokens;
    if (!tokens) return undefined;
    const token = tokens.access_token;
    const account = tokens.account_id;
    if (typeof token !== 'string' || token.length > 16384 || !/^[A-Za-z0-9._~+\/-]+=*$/.test(token) ||
      typeof account !== 'string' || account.length > 256 || !/^[A-Za-z0-9_-]+$/.test(account)) return undefined;
    return { access_token: token, account_id: account };
  } catch {
    return undefined;
  }
}

export function validLogin(text: string): boolean {
  return credentials(text) !== undefined;
}

// codex-backend-openapi-models/src/models/rate_limit_status_payload.rs:97-154.
const PLANS: Map<string, string> = new Map<string, string>([
  ['guest', 'Guest'], ['free', 'Free'], ['go', 'Go'], ['plus', 'Plus'], ['pro', 'Pro'],
  ['prolite', 'Pro Lite'], ['promax', 'Pro Max'], ['free_workspace', 'Free Workspace'], ['team', 'Team'],
  ['self_serve_business_prolite', 'Business Pro Lite'], ['self_serve_business_usage_based', 'Business'],
  ['business', 'Business'], ['ent26', 'Enterprise'], ['hc_consumption', 'HC Consumption'],
  ['law', 'Law'], ['finserv', 'FinServ'], ['enterprise_cbp_automation', 'Enterprise'],
  ['enterprise_cbp_usage_based', 'Enterprise'], ['education', 'Education'], ['quorum', 'Quorum'],
  ['k12', 'K12'], ['enterprise', 'Enterprise'], ['edu', 'Edu'], ['edu_plus', 'Edu Plus'],
  ['edu_pro', 'Edu Pro'], ['sci', 'Sci'], ['sci_plus', 'Sci Plus']
]);

interface UsageWindow {
  used_percent: number;
  limit_window_seconds: number;
  reset_at?: number | null;
  reset_after_seconds?: number | null;
}

interface Limits {
  primary_window?: UsageWindow | null;
  secondary_window?: UsageWindow | null;
}

interface Payload {
  plan_type?: string;
  rate_limit?: Limits | null;
}

// backend-client/src/client.rs:832-844: retain actual duration; convert epoch seconds to UI milliseconds.
function appendPeriod(reading: Reading, window: UsageWindow | null | undefined): boolean {
  if (window === null || window === undefined) return true;
  const used = window.used_percent;
  const seconds = window.limit_window_seconds;
  if (!Number.isFinite(used) || used < 0 || used > 100 || !Number.isInteger(seconds) ||
    seconds <= 0 || seconds > 2147483647) return false;
  const at = window.reset_at ?? 0;
  const after = window.reset_after_seconds;
  if (!Number.isInteger(at) || at < 0 || at > 9999999999) return false;
  let reset = at * 1000;
  if (!reset && after !== undefined && after !== null) {
    if (!Number.isInteger(after) || after < 0 || after > 2147483647) return false;
    reset = reading.time + after * 1000;
  }
  const period: QuotaPeriod = { minutes: seconds / 60, used: used, reset: reset };
  reading.periods.push(period);
  return true;
}

function parseUsage(body: string): Reading {
  if (body.length > RESPONSE_LIMIT) return new Reading('invalid');
  try {
    const payload = JSON.parse(body) as Payload;
    if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return new Reading('invalid');
    const limits = payload.rate_limit;
    if (limits === null || limits === undefined) return new Reading('unavailable');
    if (typeof limits !== 'object' || Array.isArray(limits)) return new Reading('invalid');
    const reading = new Reading('ok');
    reading.time = Date.now();
    if (!appendPeriod(reading, limits.primary_window) || !appendPeriod(reading, limits.secondary_window)) {
      return new Reading('invalid');
    }
    if (!reading.periods.length) return new Reading('unavailable');
    if (typeof payload.plan_type === 'string') reading.plan = PLANS.get(payload.plan_type) ?? '';
    return reading;
  } catch {
    return new Reading('invalid');
  }
}

export async function queryUsage(text: string): Promise<Reading> {
  const tokens = credentials(text);
  if (!tokens) return new Reading('format');
  let request: http.HttpRequest | undefined = undefined;
  try {
    request = http.createHttp();
    // backend-client/src/client/rate_limit_resets.rs:69-81,128-133. Passive GET only.
    const response = await request.request('https://chatgpt.com/backend-api/wham/usage', {
      method: http.RequestMethod.GET,
      header: {
        'Authorization': 'Bearer ' + tokens.access_token,
        'ChatGPT-Account-Id': tokens.account_id,
        'User-Agent': 'QuotaLens/1.5.1',
        'Accept': 'application/json',
        'Cache-Control': 'no-store'
      },
      maxRedirects: 0, // NetworkKit API 23+: never forward credentials to another URL.
      usingCache: false,
      maxLimit: RESPONSE_LIMIT,
      connectTimeout: 5000,
      readTimeout: 10000,
      expectDataType: http.HttpDataType.STRING
    });
    const status = response.responseCode;
    if (status === 401) return new Reading('auth');
    if (status === 403) return new Reading('forbidden');
    if (status === 429) return new Reading('limited');
    if (status < 200 || status >= 300) return new Reading('upstream');
    return typeof response.result === 'string' ? parseUsage(response.result) : new Reading('invalid');
  } catch (error) {
    const code = (error as BusinessError)?.code;
    if (code === 2300028) return new Reading('timeout');
    if (code === 2300047) return new Reading('upstream');
    if (code === 2300063) return new Reading('invalid');
    return new Reading('network');
  } finally {
    request?.destroy();
  }
}
