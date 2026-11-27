import { http } from '@kit.NetworkKit';
import {
  Account, Parcel, Forecast, StationInfo, PickupApi, ApiError,
  ManagedParcel, ParcelSearchResult, ShelfLayout, OcrCandidate, OcrResult,
  GateStatus, GateResult, Occupancy
} from './PickupApi';
import { SERVER_URL } from './config';
import { readImageBytes } from './ScanHelper';

// 请求体类型定义（ArkTS 要求对象字面量显式声明类型）
interface Credentials { username: string; password: string }
interface PasswordChange { current_password: string; new_password: string }
interface ForecastQuery { day: string; earliest: string; latest: string; excluded_ids: number[] }
interface ScanQuery { code: string }
interface ParcelCreate { username: string; code: string; shelf: string; level: string; suffix: string }
interface ShelfCreateQuery { id: string }

// 全局业务状态（ComponentV2 风格）：用 @ObservedV2 + @Trace 做可观察状态，
// 各页面通过 getContext 注入同一个实例共享登录态和业务数据。
@ObservedV2
export class AppState {
  // —— 登录态 ——
  @Trace account: Account | null = null;
  @Trace api: PickupApi | null = null;
  @Trace busy: boolean = false;
  @Trace message: string = '';
  // 提示是否为错误（决定顶部条的颜色：错误红、成功绿）
  @Trace messageIsError: boolean = false;
  @Trace username: string = '';
  @Trace password: string = '';
  @Trace registering: boolean = false;

  // —— 我的待取包裹（普通用户）——
  @Trace station: StationInfo | null = null;
  @Trace parcels: Parcel[] = [];
  // 进出站打卡：闸机刷卡后进出时间会被记下来，错峰模型用它算停留时长
  @Trace stationInside: boolean = false;
  @Trace stationEnterAt: string = '';
  @Trace stationMinutes: number = 0;
  // 场内实时人数：所有登录用户都能在顶部看到（接口只给人数，不暴露是谁）
  @Trace occupancyCount: number = 0;
  @Trace occupancyToday: number = 0;
  @Trace occupancyAt: string = '';

  // —— 错峰计划 ——
  @Trace day: string = '';  @Trace earliest: string = '10:00';
  @Trace latest: string = '23:59';
  // false = 按预计等待从短到长；true = 按时间先后
  @Trace sortByTime: boolean = false;
  @Trace forecast: Forecast | null = null;

  // —— 扫码取件 ——
  @Trace code: string = '';
  @Trace scanned: Parcel | null = null;
  // 截图识别出来的候选包裹码
  @Trace ocrCandidates: OcrCandidate[] = [];
  @Trace recognizing: boolean = false;

  // —— 包裹管理（管理员）——
  @Trace parcelResults: ParcelSearchResult | null = null;
  @Trace parcelFilterUsername: string = '';
  @Trace parcelFilterSuffix: string = '';
  @Trace parcelFilterStatus: string = '';
  @Trace parcelPage: number = 1;
  // 单件录入（扫码/手输面单码 + 手动选货架）
  @Trace newParcelUsername: string = '';
  @Trace newParcelCode: string = '';
  @Trace newParcelShelf: string = '';
  @Trace newParcelLevel: string = '';
  @Trace newParcelSuffix: string = '';

  // —— 货架管理（管理员）——
  @Trace shelfLayout: ShelfLayout | null = null;
  @Trace newShelfId: string = '';

  // —— 改密码 ——
  @Trace changing: boolean = false;
  @Trace currentPassword: string = '';
  @Trace newPassword: string = '';

  // —— 工具方法 ——
  private async run(task: () => Promise<void>): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.message = '';
    this.messageIsError = false;
    try {
      await task();
    } catch (failure) {
      this.messageIsError = true;
      // 只有「已登录状态下」的 401 才当作会话过期；登录接口本身的 401 是账号密码错误
      if (failure instanceof ApiError && failure.status === 401 && this.account) {
        this.api = null;
        this.account = null;
        this.password = '';
        this.message = '登录已失效，请重新登录。';
      } else {
        const error = failure as Error;
        this.message = error.message || '请求失败，请检查连接。';
      }
    } finally {
      this.busy = false;
    }
  }

  async authenticate(): Promise<void> {
    await this.run(async () => {
      const client = new PickupApi(SERVER_URL);
      const action = this.registering ? 'register' : 'login';
      const credentials: Credentials = { username: this.username.trim(), password: this.password };
      const account = await client.call<Account>('/api/auth/' + action, JSON.stringify(credentials));
      this.api = client;
      this.account = account;
      this.password = '';
      if (account.role === 'user') await this.loadPickups(client);
    });
  }

  private hoursFor(day: string, station: StationInfo): string[] {
    const weekday = new Date(day + 'T12:00:00+08:00').getUTCDay();
    return weekday === 6 || weekday === 0 ? station.station.operating_hours.weekend :
      station.station.operating_hours.weekday;
  }

  // 取当前时间的上一个半点：15:58 → 15:30，17:00 → 17:00
  private floorHalfHour(value: string): string {
    const parts = value.split(':');
    const hour = parts.length > 0 ? parseInt(parts[0], 10) : 0;
    const minute = parts.length > 1 ? parseInt(parts[1], 10) : 0;
    const total = (isNaN(hour) ? 0 : hour) * 60 + (isNaN(minute) ? 0 : minute);
    const floored = Math.floor(total / 30) * 30;
    const hh = Math.floor(floored / 60);
    const mm = floored % 60;
    return (hh < 10 ? '0' + hh : '' + hh) + ':' + (mm < 10 ? '0' + mm : '' + mm);
  }

  // 普通用户：只拉站点基础信息（营业时间）和自己的待取包裹，不再有站内路线
  async loadPickups(client: PickupApi): Promise<void> {
    const station = await client.call<StationInfo>('/api/station');
    const parcels = await client.call<Parcel[]>('/api/parcels/mine');
    this.station = station;
    this.parcels = parcels;
    await this.refreshGateStatus(client);
    if (!this.day) {
      const todayHours = this.hoursFor(station.today, station);
      const dayIsToday = station.current_time < todayHours[1];
      this.day = dayIsToday ? station.today : station.tomorrow;
      const opening = this.hoursFor(this.day, station)[0];
      const nearest = this.floorHalfHour(station.current_time);
      // 最早到站默认取当前时间的上一个半点（不早于开门），最晚到站默认到当天结束
      this.earliest = dayIsToday && nearest > opening ? nearest : opening;
      this.latest = '23:59';
    }
  }

  // 自己是不是还在场内（打卡状态）
  async refreshGateStatus(client: PickupApi): Promise<void> {
    const status = await client.call<GateStatus>('/api/gate/status');
    this.stationInside = status.inside;
    this.stationEnterAt = status.enter_at ?? '';
    this.stationMinutes = status.minutes ?? 0;
  }

  // 场内实时人数：不经过 run()，失败也不打扰用户（顶部信息条是附加信息）
  async refreshOccupancy(): Promise<void> {
    const client = this.api;
    if (!client || !this.account) return;
    try {
      const result = await client.call<Occupancy>('/api/gate/occupancy');
      this.occupancyCount = result.count;
      this.occupancyToday = result.today_visits;
      this.occupancyAt = result.checked_at;
    } catch (error) {
      // 静默失败：下一次定时器会再试
    }
  }

  // 到站打卡：进站刷卡（演示版由 App 代刷）
  enterStation(): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      const result = await client.call<GateResult>('/api/gate/enter', '{}');
      this.messageIsError = false;
      this.message = result.reused ? '你已经在场内，这次不重复记录。' : '已记录进站时间。';
      await this.refreshGateStatus(client);
    });
  }

  // 离站打卡：出站刷卡，这一段的停留时长当场进入错峰模型
  exitStation(): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      const result = await client.call<GateResult>('/api/gate/exit', '{}');
      this.messageIsError = false;
      this.message = '已记录离站，本次在场 ' + result.dwell_minutes + ' 分钟。';
      await this.refreshGateStatus(client);
    });
  }

  refresh(): void {
    const client = this.api;
    if (client) {
      this.run(async () => { await this.loadPickups(client); });
    }
  }

  compare(): void {
    const client = this.api;
    if (client) {
      this.run(async () => {
        const query: ForecastQuery = {
          day: this.day.trim(), earliest: this.earliest.trim(), latest: this.latest.trim(),
          excluded_ids: []
        };
        this.forecast = await client.call<Forecast>('/api/forecasts', JSON.stringify(query));
      });
    }
  }

  lookup(value: string): void {
    const client = this.api;
    if (this.busy || !client || this.account?.role !== 'admin' || !value.trim()) return;
    this.code = value.trim();
    this.scanned = null;
    this.run(async () => {
      const query: ScanQuery = { code: this.code };
      this.scanned = await client.call<Parcel>('/api/admin/pickup/lookup', JSON.stringify(query));
    });
  }

  // 清空扫码取件页的输入、识别结果与提示
  clearScan(): void {
    this.code = '';
    this.scanned = null;
    this.ocrCandidates = [];
    this.message = '';
    this.messageIsError = false;
  }

  // 拍照识别取件码：把图片上传给后端 OCR，识别出候选包裹码
  async recognizeImage(uri: string): Promise<void> {
    const client = this.api;
    if (!client || this.account?.role !== 'admin') return;
    if (this.recognizing || this.busy) return;
    this.recognizing = true;
    this.message = '';
    this.messageIsError = false;
    this.ocrCandidates = [];
    this.scanned = null;
    try {
      const mime: string = uri.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
      const bytes: ArrayBuffer = await readImageBytes(uri);
      const result: OcrResult = await client.postImage<OcrResult>('/api/ocr', bytes, mime);
      const candidates: OcrCandidate[] = result.candidates ?? [];
      if (candidates.length === 0) {
        this.messageIsError = true;
        this.message = '没认出包裹码，拍清楚一点，或手动输入。';
        return;
      }
      this.ocrCandidates = candidates;
      if (candidates.length === 1) {
        this.lookup(candidates[0].code);
      } else {
        this.message = '识别到 ' + candidates.length + ' 个码，点一个继续。';
      }
    } catch (error) {
      this.messageIsError = true;
      this.message = error instanceof Error ? error.message : '图片识别失败，请重试。';
    } finally {
      this.recognizing = false;
    }
  }

  finish(id: number, remove: boolean): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      if (remove) await client.call<Object>('/api/admin/parcels/' + id, undefined, http.RequestMethod.DELETE);
      else await client.call<Object>('/api/admin/pickup/' + id, '{}');
      this.scanned = null;
      this.code = '';
      this.message = remove ? '包裹已删除。' : '包裹已核验出库。';
    });
  }

  logout(): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      await client.call<Object>('/api/auth/logout', '{}');
      this.reset();
    });
  }

  changePassword(): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      const change: PasswordChange = { current_password: this.currentPassword, new_password: this.newPassword };
      await client.call<Object>('/api/auth/password', JSON.stringify(change));
      this.currentPassword = '';
      this.newPassword = '';
      this.changing = false;
      this.message = '密码已修改。';
    });
  }

  // —— 包裹管理 ——
  // 内部拉取方法：不经过 run()，便于在其它 run() 任务内部复用（busy 期间 run() 会直接丢弃请求）
  private async fetchParcels(page: number): Promise<void> {
    const client = this.api;
    if (!client) return;
    const params: string[] = [
      'username=' + encodeURIComponent(this.parcelFilterUsername.trim()),
      'suffix=' + encodeURIComponent(this.parcelFilterSuffix.trim()),
      'status=' + this.parcelFilterStatus,
      'page=' + page.toString()
    ];
    this.parcelPage = page;
    this.parcelResults = await client.call<ParcelSearchResult>('/api/admin/parcels?' + params.join('&'));
  }

  loadParcels(page: number): void {
    const client = this.api;
    if (!client || this.account?.role !== 'admin') return;
    this.run(async () => {
      await this.fetchParcels(page);
    });
  }

  searchParcels(): void {
    this.loadParcels(1);
  }

  // 进入包裹管理：一次 run 里同时拉货架（供录入选择）和列表，避免 busy 锁丢请求
  openParcels(page: number): void {
    const client = this.api;
    if (!client || this.account?.role !== 'admin') return;
    this.run(async () => {
      await this.fetchShelves();
      await this.fetchParcels(page);
    });
  }

  // 清空查询条件并回到第一页
  clearParcelFilters(): void {
    this.parcelFilterUsername = '';
    this.parcelFilterSuffix = '';
    this.parcelFilterStatus = '';
    this.loadParcels(1);
  }

  // 单件录入：面单码来自扫码或手输，货架/层/尾号由管理员填
  createParcel(): void {
    const client = this.api;
    if (!client || this.account?.role !== 'admin') return;
    const username: string = this.newParcelUsername.trim();
    const code: string = this.newParcelCode.trim();
    const shelf: string = this.newParcelShelf;
    const level: string = this.newParcelLevel.trim();
    const suffix: string = this.newParcelSuffix.trim();
    if (!username || !code || !shelf || !level || !suffix) {
      this.messageIsError = true;
      this.message = '请填写用户名、包裹码、货架、层和面单尾号。';
      return;
    }
    if (!/^[0-9]{1,2}$/.test(level)) {
      this.messageIsError = true;
      this.message = '层数请填 1-2 位数字。';
      return;
    }
    if (!/^[0-9]{4}$/.test(suffix)) {
      this.messageIsError = true;
      this.message = '面单尾号请填 4 位数字。';
      return;
    }
    this.run(async () => {
      const query: ParcelCreate = {
        username: username, code: code, shelf: shelf, level: level, suffix: suffix
      };
      await client.call<Object>('/api/admin/parcels', JSON.stringify(query));
      this.newParcelUsername = '';
      this.newParcelCode = '';
      this.newParcelLevel = '';
      this.newParcelSuffix = '';
      this.message = '包裹已录入。';
      await this.fetchParcels(1);
    });
  }

  deleteParcel(id: number): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      await client.call<Object>('/api/admin/parcels/' + id, undefined, http.RequestMethod.DELETE);
      this.message = '包裹已删除。';
      await this.fetchParcels(this.parcelPage);
    });
  }

  // —— 货架管理 ——
  private async fetchShelves(): Promise<void> {
    const client = this.api;
    if (!client) return;
    const layout = await client.call<ShelfLayout>('/api/admin/shelves');
    this.shelfLayout = layout;
    // 录入包裹时货架默认选中第一个，管理员可以改
    if (!this.newParcelShelf && layout.shelves.length > 0) {
      this.newParcelShelf = layout.shelves[0].id;
    }
  }

  loadShelves(): void {
    const client = this.api;
    if (!client || this.account?.role !== 'admin') return;
    this.run(async () => {
      await this.fetchShelves();
    });
  }

  addShelf(): void {
    const client = this.api;
    if (!client || this.account?.role !== 'admin') return;
    const id: string = this.newShelfId.trim().toUpperCase();
    if (!id) {
      this.messageIsError = true;
      this.message = '请填写货架编号，例如 D1。';
      return;
    }
    this.run(async () => {
      const query: ShelfCreateQuery = { id: id };
      await client.call<Object>('/api/admin/shelves', JSON.stringify(query));
      this.newShelfId = '';
      this.message = '货架已新增。';
      await this.fetchShelves();
    });
  }

  removeShelf(id: string): void {
    const client = this.api;
    if (!client) return;
    this.run(async () => {
      await client.call<Object>('/api/admin/shelves/' + encodeURIComponent(id), undefined, http.RequestMethod.DELETE);
      this.message = '货架已删除。';
      await this.fetchShelves();
    });
  }

  reset(): void {
    this.account = null;
    this.api = null;
    this.station = null;
    this.parcels = [];
    this.forecast = null;
    this.scanned = null;
    this.day = '';
    this.code = '';
    this.password = '';
    this.currentPassword = '';
    this.newPassword = '';
    this.registering = false;
    this.changing = false;
    this.parcelResults = null;
    this.parcelFilterUsername = '';
    this.parcelFilterSuffix = '';
    this.parcelFilterStatus = '';
    this.parcelPage = 1;
    this.newParcelUsername = '';
    this.newParcelCode = '';
    this.newParcelShelf = '';
    this.newParcelLevel = '';
    this.newParcelSuffix = '';
    this.shelfLayout = null;
    this.newShelfId = '';
    this.sortByTime = false;
    this.stationInside = false;
    this.stationEnterAt = '';
    this.stationMinutes = 0;
  }
}
