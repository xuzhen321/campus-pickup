import { AppState } from '../AppState';
import { Parcel } from '../PickupApi';
import { Theme } from '../Theme';

// 货架分组（普通用户待取包裹按货架归类）
interface ShelfGroup {
  shelf: string;
  items: Parcel[];
}

// 我的待取包裹：只列有哪些包裹还没取，不再有站内地图和取件路线
@ComponentV2
export struct ParcelListPage {
  @Require @Param state: AppState;

  aboutToAppear(): void {
    this.state.refresh();
  }

  private groups(): ShelfGroup[] {
    const groups: ShelfGroup[] = [];
    this.state.parcels.forEach((parcel: Parcel): void => {
      const index: number = groups.findIndex((group: ShelfGroup): boolean => group.shelf === parcel.shelf);
      if (index >= 0) {
        groups[index].items.push(parcel);
      } else {
        groups.push({ shelf: parcel.shelf, items: [parcel] });
      }
    });
    groups.sort((left: ShelfGroup, right: ShelfGroup): number => left.shelf.localeCompare(right.shelf));
    return groups;
  }

  @Builder
  parcelRow(parcel: Parcel) {
    Row() {
      Column({ space: 3 }) {
        Row({ space: 8 }) {
          Text(parcel.level ? `第 ${Number(parcel.level)} 层` : '层号待确认')
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
          if (parcel.suffix) {
            Text(`尾号 ${parcel.suffix}`).fontSize(13).fontColor(Theme.HINT);
          }
        }
        Text(parcel.code).fontSize(13).fontColor(Theme.HINT);
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1);
    }
    .width('100%')
    .padding(12)
    .backgroundColor(Theme.LIGHT)
    .borderRadius(10);
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Column({ space: 4 }) {
            Text('我的待取包裹').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY);
            Text(`共 ${this.state.parcels.length} 件待取`).fontSize(13).fontColor(Theme.HINT);
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1);
          Button('刷新', { type: ButtonType.Normal })
            .height(36).fontSize(13)
            .backgroundColor(Theme.CARD).fontColor(Theme.ACCENT)
            .borderRadius(18).borderWidth(1).borderColor('#DCE7E3')
            .padding({ left: 14, right: 14 })
            .onClick(() => { this.state.refresh(); });
        }
        .width('100%');

        Column({ space: 10 }) {
        Row() {
          Column({ space: 4 }) {
            Text('进出站打卡').fontSize(16).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
            Text(this.state.stationInside ? `已进站 ${this.state.stationMinutes} 分钟` : '进站刷一次、离站刷一次，模型就用上了')
              .fontSize(12).fontColor(Theme.HINT);
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1);
          Text(this.state.stationInside ? '在场内' : '未进站')
            .fontSize(12)
            .fontColor(this.state.stationInside ? Theme.CARD : Theme.HINT)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .backgroundColor(this.state.stationInside ? Theme.ACCENT : Theme.LIGHT)
            .borderRadius(12);
        }
        .width('100%');

        Row({ space: 10 }) {
          Button(this.state.stationInside ? '已进站' : '到站打卡', { type: ButtonType.Normal })
            .layoutWeight(1).height(42).fontSize(14)
            .backgroundColor(this.state.stationInside ? '#DCE7E3' : Theme.PRIMARY)
            .fontColor(this.state.stationInside ? Theme.HINT : Theme.CARD)
            .borderRadius(10)
            .enabled(!this.state.stationInside)
            .onClick(() => { this.state.enterStation(); });
          Button('离站打卡', { type: ButtonType.Normal })
            .layoutWeight(1).height(42).fontSize(14)
            .backgroundColor(Theme.CARD).fontColor(Theme.ACCENT)
            .borderRadius(10).borderWidth(1).borderColor('#DCE7E3')
            .enabled(this.state.stationInside)
            .onClick(() => { this.state.exitStation(); });
        }
        .width('100%');
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.CARD)
        .borderRadius(Theme.RADIUS);

        if (this.state.parcels.length === 0) {
          Column({ space: 6 }) {
            Text('暂无待取包裹').fontSize(16).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
            Text('包裹入库后会自动显示在这里。').fontSize(13).fontColor(Theme.HINT);
          }
          .alignItems(HorizontalAlign.Center)
          .width('100%')
          .padding({ top: 40, bottom: 40 })
          .backgroundColor(Theme.CARD)
          .borderRadius(Theme.RADIUS);
        } else {
          ForEach(this.groups(), (group: ShelfGroup) => {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text(group.shelf)
                  .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .backgroundColor('#DCEFE8')
                  .borderRadius(8);
                Text(`${group.shelf} 货架`).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
                Blank();
                Text(`${group.items.length} 件`).fontSize(13).fontColor(Theme.HINT);
              }
              .width('100%');

              ForEach(group.items, (parcel: Parcel) => {
                this.parcelRow(parcel);
              }, (parcel: Parcel): string => parcel.id.toString());

            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.CARD)
            .borderRadius(Theme.RADIUS);
          }, (group: ShelfGroup): string => group.shelf);
        }

        Text('课程原型 · 合成数据').fontSize(12).fontColor('#9DB4AD').margin({ top: 8 });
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
