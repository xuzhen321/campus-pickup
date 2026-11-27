import { common } from '@kit.AbilityKit';
import { AppState } from '../AppState';
import { ManagedParcel, ParcelSearchResult } from '../PickupApi';
import { scanParcelCode } from '../ScanHelper';
import { Theme } from '../Theme';

// 包裹管理页面（管理员，ComponentV2 风格）：单件录入（扫码/手输 + 选货架）、查询、删除
@ComponentV2
export struct ParcelManagePage {
  @Require @Param state: AppState;

  private statusLabel(status: string): string {
    if (status === 'pending') return '待取件';
    if (status === 'picked_up') return '已取件';
    return '已删除';
  }

  // 状态筛选项：界面显示中文，提交给后端的仍是枚举值
  private statusOptions(): SelectOption[] {
    const options: SelectOption[] = [
      { value: '全部状态' }, { value: '待取件' }, { value: '已取件' }, { value: '已删除' }
    ];
    return options;
  }

  private statusValues(): string[] {
    const values: string[] = ['', 'pending', 'picked_up', 'discarded'];
    return values;
  }

  private statusIndex(): number {
    const index = this.statusValues().indexOf(this.state.parcelFilterStatus);
    return index < 0 ? 0 : index;
  }

  // 货架下拉：只能从站内已有货架里选
  private shelfIds(): string[] {
    const ids: string[] = [];
    const layout = this.state.shelfLayout;
    if (layout) {
      for (let index = 0; index < layout.shelves.length; index++) {
        ids.push(layout.shelves[index].id);
      }
    }
    return ids;
  }

  private shelfOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    const ids = this.shelfIds();
    for (let index = 0; index < ids.length; index++) {
      options.push({ value: ids[index] + ' 货架' });
    }
    return options;
  }

  private shelfIndex(): number {
    const index = this.shelfIds().indexOf(this.state.newParcelShelf);
    return index < 0 ? 0 : index;
  }

  private async scanCode(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const value = await scanParcelCode(context);
    if (value === '') {
      this.state.messageIsError = true;
      this.state.message = '未获得相机权限，请在系统设置中开启，或手动输入包裹码。';
      return;
    }
    if (!value) return;
    this.state.newParcelCode = value.trim().toUpperCase();
    this.state.messageIsError = false;
    this.state.message = '已读取面单码：' + this.state.newParcelCode;
  }

  @Builder
  sectionTitle(title: string) {
    Text(title).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY).margin({ top: 8 });
  }

  @Builder
  parcelRow(parcel: ManagedParcel) {
    Column({ space: 6 }) {
      Row() {
        Text(parcel.code).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
        Blank();
        Text(this.statusLabel(parcel.status)).fontSize(12).fontColor(Theme.HINT)
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .backgroundColor(Theme.LIGHT).borderRadius(10);
      }.width('100%');
      Row() {
        Text(parcel.username + ' · ' + parcel.shelf + ' 货架 · 第 ' + parcel.level + ' 层 · 尾号 ' + parcel.suffix)
          .fontSize(13).fontColor(Theme.HINT).layoutWeight(1);
        if (parcel.status === 'pending') {
          Button('删除', { type: ButtonType.Normal }).height(28)
            .padding({ left: 14, right: 14 })
            .backgroundColor(Theme.DANGER_SOFT).fontColor(Theme.DANGER).fontSize(12)
            .borderRadius(14).onClick(() => { this.state.deleteParcel(parcel.id); });
        }
      }.width('100%');
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(12)
    .backgroundColor(Theme.CARD)
    .borderRadius(Theme.RADIUS);
  }

  @Builder
  paginationBar(results: ParcelSearchResult) {
    Row({ space: 8 }) {
      Button('上一页', { type: ButtonType.Normal }).layoutWeight(1).height(40)
        .backgroundColor(Theme.CARD).fontColor(Theme.PRIMARY).fontSize(14)
        .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
        .enabled(results.page > 1)
        .onClick(() => { this.state.loadParcels(results.page - 1); });
      Button('下一页', { type: ButtonType.Normal }).layoutWeight(1).height(40)
        .backgroundColor(Theme.CARD).fontColor(Theme.PRIMARY).fontSize(14)
        .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
        .enabled(results.page < Math.max(1, Math.ceil(results.total / results.page_size)))
        .onClick(() => { this.state.loadParcels(results.page + 1); });
    }.width('100%');
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // 单件录入：面单码可以扫码，也可以手输；货架/层/尾号由管理员填
        this.sectionTitle('录入包裹');
        Text('扫码或手动输入面单码，再选择货架并填写层数与尾号。')
          .fontSize(12).fontColor(Theme.HINT);
        TextInput({ text: this.state.newParcelUsername, placeholder: '用户名（包裹所属的普通用户）' })
          .height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
          .onChange((value: string) => { this.state.newParcelUsername = value; });
        Row({ space: 8 }) {
          TextInput({ text: this.state.newParcelCode, placeholder: '包裹码（面单条码）' })
            .layoutWeight(1).height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
            .onChange((value: string) => { this.state.newParcelCode = value; });
          Button('扫码', { type: ButtonType.Normal }).height(44).width(76)
            .backgroundColor(Theme.LIGHT).fontColor(Theme.PRIMARY).fontSize(14)
            .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
            .onClick(() => { this.scanCode(); });
        }.width('100%');
        if (this.shelfIds().length > 0) {
          Select(this.shelfOptions())
            .selected(this.shelfIndex())
            .value(this.shelfOptions()[this.shelfIndex()].value)
            .width('100%')
            .onSelect((index: number) => {
              this.state.newParcelShelf = this.shelfIds()[index];
            });
        } else {
          Text('还没有货架，请先到「货架管理」新增。').fontSize(13).fontColor(Theme.DANGER);
        }
        Row({ space: 8 }) {
          TextInput({ text: this.state.newParcelLevel, placeholder: '层（如 3）' })
            .layoutWeight(1).height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
            .type(InputType.Number)
            .onChange((value: string) => { this.state.newParcelLevel = value; });
          TextInput({ text: this.state.newParcelSuffix, placeholder: '尾号（4 位）' })
            .layoutWeight(1).height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
            .type(InputType.Number).maxLength(4)
            .onChange((value: string) => { this.state.newParcelSuffix = value; });
        }.width('100%');
        Button('录入包裹').width('100%').height(44)
          .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS)
          .onClick(() => { this.state.createParcel(); });

        // 查询
        this.sectionTitle('查询包裹');
        TextInput({ text: this.state.parcelFilterUsername, placeholder: '用户名（可选）' })
          .height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
          .onChange((value: string) => { this.state.parcelFilterUsername = value; });
        TextInput({ text: this.state.parcelFilterSuffix, placeholder: '面单尾号（可选）' })
          .height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
          .onChange((value: string) => { this.state.parcelFilterSuffix = value; });
        Row({ space: 8 }) {
          Select(this.statusOptions())
            .selected(this.statusIndex())
            .value(this.statusOptions()[this.statusIndex()].value)
            .layoutWeight(1)
            .onSelect((index: number) => {
              this.state.parcelFilterStatus = this.statusValues()[index];
            });
          Button('查询').height(44).backgroundColor(Theme.ACCENT).borderRadius(Theme.RADIUS)
            .onClick(() => { this.state.searchParcels(); });
          Button('清空', { type: ButtonType.Normal }).height(44)
            .padding({ left: 16, right: 16 })
            .backgroundColor(Theme.CARD).fontColor(Theme.PRIMARY).fontSize(14)
            .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
            .onClick(() => { this.state.clearParcelFilters(); });
        }.width('100%');

        // 结果列表
        if (this.state.parcelResults) {
          Text('共 ' + this.state.parcelResults.total + ' 件 · 第 ' + this.state.parcelResults.page + ' 页')
            .fontSize(13).fontColor(Theme.HINT);
          if (this.state.parcelResults.items.length === 0) {
            Text('没有符合条件的包裹。').fontColor(Theme.HINT);
          }
          // key 里带上状态：ForEach 按 key 复用子组件，只用 id 的话状态变了界面不会刷新
          ForEach(this.state.parcelResults.items, (parcel: ManagedParcel) => {
            this.parcelRow(parcel);
          }, (parcel: ManagedParcel): string => parcel.id.toString() + '-' + parcel.status);

          if (this.state.parcelResults.total > this.state.parcelResults.page_size) {
            this.paginationBar(this.state.parcelResults);
          }
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: Theme.PADDING, right: Theme.PADDING, top: Theme.PADDING, bottom: 24 });
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .height('100%');
  }
}
