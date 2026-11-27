import { AppState } from '../AppState';
import { Arrival } from '../PickupApi';
import { Theme } from '../Theme';

// 错峰计划页面（ComponentV2 风格）
@ComponentV2
export struct ForecastPage {
  @Require @Param state: AppState;

  // 列表显示顺序：默认按预计等待从短到长，可切换成按时间先后
  private displayCandidates(): Arrival[] {
    const forecast = this.state.forecast;
    if (!forecast) return [];
    if (!this.state.sortByTime) return forecast.candidates;
    const sorted: Arrival[] = forecast.candidates.slice();
    sorted.sort((left: Arrival, right: Arrival): number => left.time.localeCompare(right.time));
    return sorted;
  }

  @Builder
  sortChip(label: string, byTime: boolean) {
    Button(label)
      .height(36)
      .fontSize(14)
      .layoutWeight(1)
      .borderRadius(18)
      .backgroundColor(this.state.sortByTime === byTime ? Theme.PRIMARY : Theme.CARD)
      .fontColor(this.state.sortByTime === byTime ? Color.White : Theme.HINT)
      .onClick(() => {
        this.state.sortByTime = byTime;
      });
  }

  @Builder
  arrivalCard(slot: Arrival, top: boolean) {
    Column({ space: 6 }) {
      Row() {
        Text(slot.time).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY);
        if (top) {
          Text('等待最短')
            .fontSize(11)
            .fontColor(Theme.PRIMARY)
            .backgroundColor(Theme.LIGHT)
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .margin({ left: 6 });
        }
        Blank();
        Text('预计排队 ' + slot.wait_minutes + ' 分钟')
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor(Theme.ACCENT);
      }.width('100%');
      Text('常见 ' + slot.usual_low_minutes + '–' + slot.usual_high_minutes + ' 分钟')
        .fontSize(13).fontColor(Theme.HINT);
      Text('找件与核验约 ' + slot.service_minutes + ' 分钟').fontSize(13).fontColor(Theme.HINT);
      if (slot.basis) {
        Text(slot.basis).fontSize(12).fontColor(Theme.HINT);
      }
      if (slot.may_finish_after_close) {
        Text('预计离站时间可能晚于关门').fontSize(12).fontColor(Theme.DANGER);
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
    .backgroundColor(Theme.CARD)
    .borderRadius(Theme.RADIUS);
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('选择到站日期').fontSize(14).fontColor(Theme.HINT);
        TextInput({ text: this.state.day, placeholder: 'YYYY-MM-DD' })
          .height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
          .onChange((value: string) => {
            this.state.day = value;
            this.state.forecast = null;
          });

        Row({ space: 8 }) {
          Column({ space: 6 }) {
            Text('最早到站').fontSize(14).fontColor(Theme.HINT);
            TextInput({ text: this.state.earliest, placeholder: 'HH:mm' })
              .height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
              .onChange((value: string) => {
                this.state.earliest = value;
                this.state.forecast = null;
              });
          }.layoutWeight(1).alignItems(HorizontalAlign.Start);

          Column({ space: 6 }) {
            Text('最晚到站').fontSize(14).fontColor(Theme.HINT);
            TextInput({ text: this.state.latest, placeholder: 'HH:mm' })
              .height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
              .onChange((value: string) => {
                this.state.latest = value;
                this.state.forecast = null;
              });
          }.layoutWeight(1).alignItems(HorizontalAlign.Start);
        }.width('100%');

        Button('比较到站时段').width('100%').height(48)
          .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS)
          .onClick(() => { this.state.compare(); });

        if (this.state.forecast) {
          if (this.state.forecast.message) {
            Text(this.state.forecast.message).fontColor(Theme.HINT);
          }
          Row({ space: 8 }) {
            this.sortChip('按等待时间', false);
            this.sortChip('按时间顺序', true);
          }.width('100%').margin({ top: 4 });

          Text(this.state.sortByTime ? '推荐时段 · 按时间先后' : '推荐时段 · 按等待从短到长')
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY).margin({ top: 4 });

          ForEach(this.displayCandidates(), (slot: Arrival, index: number) => {
            this.arrivalCard(slot, !this.state.sortByTime && index === 0);
          }, (slot: Arrival): string => slot.time);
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
