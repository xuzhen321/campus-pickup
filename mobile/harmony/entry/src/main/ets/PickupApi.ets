import { http } from '@kit.NetworkKit';

export interface Account { username: string; role: string }
export interface Parcel {
  id: number;
  code: string;
  shelf: string;
  level: string;
  suffix: string;
  username?: string;
}
export interface Hours { weekday: string[]; weekend: string[] }
export interface Station { operating_hours: Hours }
export interface StationInfo {
  station: Station;
  today: string;
  tomorrow: string;
  current_time: string;
}
export interface Arrival {
  time: string;
  wait_minutes: number;
  usual_low_minutes: number;
  usual_high_minutes: number;
  service_minutes: number;
  may_finish_after_close: boolean;
  basis?: string;
}
export interface Forecast { candidates: Arrival[]; message: string | null; latest_sample?: string }

// 包裹管理相关类型
export interface ManagedParcel {
  id: number;
  username: string;
  code: string;
  shelf: string;
  level: string;
  suffix: string;
  status: string;
  received_at?: string;
  closed_at?: string;
}
export interface ParcelSearchResult {
  items: ManagedParcel[];
  total: number;
  page: number;
  page_size: number;
}

// 截图识别相关类型
export interface OcrCandidate {
  code: string;
  shelf: string;
  level: string;
  suffix: string;
  needs_shelf: boolean;
  confidence: number;
}
export interface OcrResult { candidates: OcrCandidate[] }

// 货架管理相关类型（只保留编号与待取件数量，不再有坐标/连接点）
export interface Shelf { id: string; pending: number }
export interface ShelfLayout { shelves: Shelf[] }

// 进出站打卡：闸机记的是「进来」「出去」两个时刻，差值就是在场停留时长
export interface GateStatus {
  inside: boolean;
  enter_at: string | null;
  minutes: number | null;
}

export interface GateResult {
  id: number;
  enter_at: string;
  exit_at?: string;
  dwell_minutes?: number;
  reused?: boolean;
}

// 场内实时人数：所有登录用户都能看到（只给人数，不暴露具体是谁）
export interface Occupancy {
  count: number;
  longest_minutes: number;
  today_visits: number;
  checked_at: string;
}

interface ErrorResponse { detail?: string }

export class ApiError extends Error {
  status: number;

  constructor(status: number, detail: string) {
    super(detail);
    this.status = status;
  }
}

export class PickupApi {
  private base: string;
  private session: string = '';

  constructor(address: string) {
    this.base = address.trim().replace(/\/+$/, '');
    if (!/^https?:\/\/(?:[a-zA-Z0-9.-]+|\[[0-9a-fA-F:]+\])(?::[0-9]+)?$/.test(this.base)) {
      throw new Error('请输入服务器地址，例如 https://pickup.example.com');
    }
  }

  // 从 Set-Cookie 原文里取出会话 token，兼容 "name=value" 与 Netscape 制表符两种写法
  private captureSession(source: string): void {
    if (!source) return;
    const index = source.indexOf('pickup_session');
    if (index < 0) return;
    const rest = source.substring(index + 'pickup_session'.length);
    const match = /^[=\t ]*([A-Za-z0-9_-]+)/.exec(rest);
    this.session = match ? 'pickup_session=' + match[1] : '';
  }

  async call<T>(path: string, body?: string, method?: http.RequestMethod): Promise<T> {
    const request = http.createHttp();
    const headers: Record<string, string> = { 'Accept': 'application/json' };
    if (body !== undefined) headers['Content-Type'] = 'application/json; charset=utf-8';
    if (this.session) headers['Cookie'] = this.session;
    const options: http.HttpRequestOptions = {
      method: method ?? (body === undefined ? http.RequestMethod.GET : http.RequestMethod.POST),
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: 8000,
      readTimeout: 10000
    };
    if (body !== undefined) options.extraData = body;
    try {
      const response = await request.request(this.base + path, options);
      const raw = response.result as string;
      // 服务器会话 Cookie：response.cookies 可能是 "name=value; Path=/" 形式，
      // 也可能是 Netscape 格式（#HttpOnly_域	FALSE	/	FALSE	过期时间	名字	值）
      this.captureSession(response.cookies);
      if (!this.session) this.captureSession(JSON.stringify(response.header));
      if (response.responseCode < 200 || response.responseCode >= 300) {
        let detail = '请求失败（HTTP ' + response.responseCode + '）';
        try {
          const error = JSON.parse(raw) as ErrorResponse;
          if (typeof error.detail === 'string') detail = error.detail;
        } catch (_) {
          // Proxies can return an HTML response.
        }
        throw new ApiError(response.responseCode, detail);
      }
      return JSON.parse(raw) as T;
    } finally {
      request.destroy();
    }
  }

  // 上传图片原始字节（截图识别），body 直接是图片内容
  async postImage<T>(path: string, data: ArrayBuffer, mime: string): Promise<T> {
    const request = http.createHttp();
    const headers: Record<string, string> = {
      'Accept': 'application/json',
      'Content-Type': mime
    };
    if (this.session) headers['Cookie'] = this.session;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: data,
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: 8000,
      readTimeout: 60000
    };
    try {
      const response = await request.request(this.base + path, options);
      const raw = response.result as string;
      this.captureSession(response.cookies);
      if (!this.session) this.captureSession(JSON.stringify(response.header));
      if (response.responseCode < 200 || response.responseCode >= 300) {
        let detail = '识别失败（HTTP ' + response.responseCode + '）';
        try {
          const error = JSON.parse(raw) as ErrorResponse;
          if (typeof error.detail === 'string') detail = error.detail;
        } catch (_) {
          // 非 JSON 响应保持默认提示
        }
        throw new ApiError(response.responseCode, detail);
      }
      return JSON.parse(raw) as T;
    } finally {
      request.destroy();
    }
  }
}
