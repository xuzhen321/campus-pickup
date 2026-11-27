import { common } from '@kit.AbilityKit';
import { AppState } from '../AppState';
import { OcrCandidate, Parcel } from '../PickupApi';
import { Theme } from '../Theme';
import { pickParcelPhoto, scanParcelCode } from '../ScanHelper';

// 扫码取件页面（管理员，ComponentV2 风格）
@ComponentV2
export struct ScanPage {
  @Require @Param state: AppState;

  private async scan(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const value = await scanParcelCode(context);
    if (value === '') {
      this.state.messageIsError = true;
      this.state.message = '未获得相机权限，请在系统设置中开启，或手动输入包裹码。';
      return;
    }
    if (!value) return;
    this.state.lookup(value);
  }

  // 拍照识别：从相册选一张取件通知/面单照片，交给后端 OCR 读出包裹码
  private async recognize(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const uri = await pickParcelPhoto(context);
    if (!uri) return;
    await this.state.recognizeImage(uri);
  }

  @Builder
  candidateRow(candidate: OcrCandidate) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(candidate.code).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
        Text(candidate.needs_shelf ? '未匹配到货架，取件时按面单核对'
          : candidate.shelf + ' 货架 · 第 ' + candidate.level + ' 层 · 尾号 ' + candidate.suffix)
          .fontSize(12).fontColor(Theme.HINT);
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1);

      Button('用这个', { type: ButtonType.Normal }).height(32)
        .padding({ left: 14, right: 14 })
        .backgroundColor(Theme.LIGHT).fontColor(Theme.PRIMARY).fontSize(13)
        .borderRadius(16)
        .onClick(() => { this.state.lookup(candidate.code); });
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(Theme.CARD)
    .borderRadius(Theme.RADIUS);
  }

  @Builder
  parcelCard(parcel: Parcel) {
    Column({ space: 10 }) {
      Text(parcel.code).fontSize(22).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY);
      Text((parcel.username ?? '') + ' · ' + parcel.shelf + ' 货架 · 第 ' + parcel.level + ' 层 · 尾号 ' +
        parcel.suffix).fontColor(Theme.HINT);
      Row({ space: 10 }) {
        Button('确认取件').layoutWeight(1).height(44)
          .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS).fontSize(15)
          .onClick(() => { this.state.finish(parcel.id, false); });
        Button('删除包裹', { type: ButtonType.Normal }).layoutWeight(1).height(44)
          .backgroundColor(Theme.DANGER_SOFT).fontColor(Theme.DANGER).fontSize(15)
          .borderRadius(Theme.RADIUS)
          .onClick(() => {
            this.getUIContext().showAlertDialog({
              title: '确认删除该包裹？',
              message: parcel.code,
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '删除', action: () => { this.state.finish(parcel.id, true); } }
            });
          });
      }.width('100%');
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .backgroundColor(Theme.CARD)
    .borderRadius(Theme.RADIUS);
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Button('打开相机扫码').width('100%').height(56).fontSize(17)
          .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS)
          .onClick(() => { this.scan(); });

        Button(this.state.recognizing ? '识别中…' : '拍照识别取件码',
          { type: ButtonType.Normal }).width('100%').height(48).fontSize(15)
          .backgroundColor(Theme.CARD).fontColor(Theme.ACCENT)
          .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
          .enabled(!this.state.recognizing)
          .onClick(() => { this.recognize(); });
        Text('选一张取件通知截图或面单照片，自动读出其中的包裹码。')
          .fontSize(12).fontColor(Theme.HINT);

        Text('或手动输入包裹码').fontColor(Theme.HINT).fontSize(13);
        TextInput({ text: this.state.code, placeholder: '包裹码' })
          .height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
          .onChange((value: string) => {
            this.state.code = value;
            this.state.scanned = null;
            this.state.ocrCandidates = [];
          });

        Row({ space: 10 }) {
          Button('查找包裹').layoutWeight(1).height(48)
            .backgroundColor(Theme.ACCENT).borderRadius(Theme.RADIUS)
            .onClick(() => { this.state.lookup(this.state.code); });
          Button('清空', { type: ButtonType.Normal }).width(96).height(48)
            .backgroundColor(Theme.CARD).fontColor(Theme.HINT).fontSize(15)
            .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
            .onClick(() => { this.state.clearScan(); });
        }.width('100%');

        if (this.state.ocrCandidates.length > 1) {
          Text('识别结果').fontSize(14).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
          ForEach(this.state.ocrCandidates, (candidate: OcrCandidate) => {
            this.candidateRow(candidate);
          }, (candidate: OcrCandidate): string => candidate.code + '-' + candidate.confidence);
        }

        if (this.state.scanned) {
          this.parcelCard(this.state.scanned);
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
