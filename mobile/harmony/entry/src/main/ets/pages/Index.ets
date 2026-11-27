import { AppState } from '../AppState';
import { Theme } from '../Theme';
import { LoginPage } from './LoginPage';
import { ParcelListPage } from './ParcelListPage';
import { ForecastPage } from './ForecastPage';
import { ScanPage } from './ScanPage';
import { ParcelManagePage } from './ParcelManagePage';
import { ShelfManagePage } from './ShelfManagePage';
import { AccountPage } from './AccountPage';

// Tab 项类型定义（ArkTS 要求对象字面量显式声明类型）
interface TabItem { title: string; icon: string }

// 应用入口（ComponentV2 风格）：底部 TabBar + 页面切换 + 顶部标题栏
@Entry
@ComponentV2
struct Index {
  // 全局业务状态：登录后按角色显示不同 Tab
  @Local state: AppState = new AppState();
  @Local currentTab: number = 0;

  // 登录 / 退出 / 切换角色时回到第一个 Tab，避免下标越界或停在无权限的页面
  @Monitor('state.account')
  onAccountChanged(): void {
    this.currentTab = 0;
    if (this.state.account) {
      this.state.refreshOccupancy();
    }
  }

  // 场内人数每 30 秒刷新一次（所有登录用户都能看到）
  private occupancyTimer: number = -1;

  aboutToAppear(): void {
    this.occupancyTimer = setInterval(() => {
      this.state.refreshOccupancy();
    }, 30000);
  }

  aboutToDisappear(): void {
    if (this.occupancyTimer !== -1) {
      clearInterval(this.occupancyTimer);
      this.occupancyTimer = -1;
    }
  }

  // 当前 Tab 标题
  private tabTitle(): string {
    if (this.state.account?.role === 'admin') {
      const adminTitles: string[] = ['扫码取件', '包裹管理', '货架管理', '我的'];
      return adminTitles[this.currentTab];
    }
    const userTitles: string[] = ['待取包裹', '错峰计划', '我的'];
    return userTitles[this.currentTab];
  }

  // 用户 Tab 列表（普通用户：取件路线 / 错峰计划 / 我的；管理员：扫码取件 / 包裹管理 / 货架管理 / 我的）
  private userTabs(): TabItem[] {
    if (this.state.account?.role === 'admin') {
      const adminTabs: TabItem[] = [
        { title: '扫码取件', icon: '📷' },
        { title: '包裹管理', icon: '📦' },
        { title: '货架管理', icon: '🗄️' },
        { title: '我的', icon: '👤' }
      ];
      return adminTabs;
    }
    const userTabs: TabItem[] = [
      { title: '待取包裹', icon: '📦' },
      { title: '错峰计划', icon: '⏱️' },
      { title: '我的', icon: '👤' }
    ];
    return userTabs;
  }

  // 切换 Tab 时按需加载数据
  private onTabChange(index: number): void {
    if (this.state.account?.role !== 'admin') {
      // 普通用户：每次切回待取包裹都刷新一次
      if (index === 0) this.state.refresh();
      return;
    }
    // 每次进入管理页都刷新一次，避免录入/删除/新增货架后看到旧数据
    if (index === 1) {
      this.state.openParcels(this.state.parcelResults ? this.state.parcelPage : 1);
    }
    if (index === 2) {
      this.state.loadShelves();
    }
  }

  @Builder
  titleBar() {
    Row() {
      Text('校园驿站').fontSize(20).fontWeight(FontWeight.Bold).fontColor(Color.White);
      Blank();
      Text(this.tabTitle()).fontSize(15).fontColor('#E3F0EB');
    }
    .width('100%')
    .padding({ left: Theme.PADDING, right: Theme.PADDING, top: 14, bottom: 14 })
    .backgroundColor(Theme.PRIMARY);
  }

  @Builder
  occupancyBar() {
    if (this.state.account) {
      Row({ space: 6 }) {
        Text('●').fontSize(10).fontColor('#2F9E6F');
        Text(`场内 ${this.state.occupancyCount} 人`)
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
        Blank();
        Text(`今日已到站 ${this.state.occupancyToday} 人次 · ${this.state.occupancyAt} 更新`)
          .fontSize(11).fontColor(Theme.HINT).maxLines(1);
      }
      .width('100%')
      .padding({ left: Theme.PADDING, right: Theme.PADDING, top: 8, bottom: 8 })
      .backgroundColor('#EEF7F3')
      .borderWidth({ bottom: 0.5 })
      .borderColor('#DCEBE4');
    }
  }

  @Builder
  tabBar() {
    Row() {
      ForEach(this.userTabs(), (tab: TabItem, index: number) => {
        Column({ space: 2 }) {
          Text(tab.icon).fontSize(20);
          Text(tab.title).fontSize(11)
            .fontColor(this.currentTab === index ? Theme.PRIMARY : '#8AA39B')
            .fontWeight(this.currentTab === index ? FontWeight.Medium : FontWeight.Normal);
        }
        .layoutWeight(1)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          this.currentTab = index;
          this.onTabChange(index);
        });
      }, (tab: TabItem): string => tab.title);
    }
    .width('100%')
    .height(56)
    .backgroundColor(Theme.CARD)
    .borderWidth({ top: 0.5 })
    .borderColor('#E2ECE8');
  }

  @Builder
  messageBanner() {
    if (this.state.busy) {
      Text('正在处理…').fontSize(13).fontColor(Theme.HINT)
        .width('100%').padding({ left: Theme.PADDING, right: Theme.PADDING, top: 8 });
    }
    if (this.state.message) {
      Text(this.state.message).fontSize(13)
        .fontColor(this.state.messageIsError ? Theme.DANGER : Theme.ACCENT)
        .width('100%')
        .padding({ left: Theme.PADDING, right: Theme.PADDING, top: 8, bottom: 4 });
    }
  }

  build() {
    Column() {
      if (this.state.account) {
        this.titleBar();
        this.occupancyBar();
        this.messageBanner();
        // 内容区必须用 layoutWeight(1) 吃掉剩余高度：
        // 子页面根节点是 height('100%') 的 Scroll，直接放在 Column 里会占满整屏，
        // 把后面的 tabBar 顶出屏幕（管理员“导航栏不见了”的原因）。
        Column() {
          if (this.state.account.role === 'admin') {
            if (this.currentTab === 0) {
              ScanPage({ state: this.state });
            } else if (this.currentTab === 1) {
              ParcelManagePage({ state: this.state });
            } else if (this.currentTab === 2) {
              ShelfManagePage({ state: this.state });
            } else {
              AccountPage({ state: this.state });
            }
          } else {
            if (this.currentTab === 0) {
              ParcelListPage({ state: this.state });
            } else if (this.currentTab === 1) {
              ForecastPage({ state: this.state });
            } else {
              AccountPage({ state: this.state });
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true);

        this.tabBar();
      } else {
        // 未登录：显示登录页
        Column() {
          this.messageBanner();
          Column() {
            LoginPage({ state: this.state });
          }
          .width('100%')
          .layoutWeight(1);
        }
        .width('100%')
        .height('100%');
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.LIGHT);
  }
}
