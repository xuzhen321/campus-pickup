import { AppState } from '../AppState';
import { Shelf } from '../PickupApi';
import { Theme } from '../Theme';

// 货架管理页面（管理员，ComponentV2 风格）：只维护货架编号，不再有坐标与连接点
@ComponentV2
export struct ShelfManagePage {
  @Require @Param state: AppState;

  aboutToAppear(): void {
    this.state.loadShelves();
  }

  @Builder
  sectionTitle(title: string) {
    Text(title).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY).margin({ top: 8 });
  }

  @Builder
  shelfRow(shelf: Shelf) {
    Row() {
      Column({ space: 2 }) {
        Text(shelf.id).fontSize(16).fontWeight(FontWeight.Medium).fontColor(Theme.PRIMARY);
        Text(`待取件 ${shelf.pending} 件`).fontSize(12).fontColor(Theme.HINT);
      }.alignItems(HorizontalAlign.Start);
      Blank();
      Button('删除', { type: ButtonType.Normal }).height(32)
        .padding({ left: 16, right: 16 })
        .backgroundColor(Theme.DANGER_SOFT).fontColor(Theme.DANGER).fontSize(13)
        .borderRadius(16).onClick(() => {
          this.getUIContext().showAlertDialog({
            title: '确认删除货架 ' + shelf.id + '？',
            message: '货架上还有待取件包裹时无法删除。',
            primaryButton: { value: '取消', action: () => {} },
            secondaryButton: { value: '删除', action: () => { this.state.removeShelf(shelf.id); } }
          });
        });
    }
    .width('100%')
    .padding(12)
    .backgroundColor(Theme.CARD)
    .borderRadius(Theme.RADIUS);
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // 新增货架：只需编号
        this.sectionTitle('新增货架');
        TextInput({ text: this.state.newShelfId, placeholder: '编号（如 D1）' })
          .height(44).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
          .onChange((value: string) => { this.state.newShelfId = value; });

        Button('新增货架').width('100%').height(44)
          .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS)
          .onClick(() => { this.state.addShelf(); });
        Text('只需填写编号，例如 D1、A3。新增后即可在录入包裹时选择。')
          .fontSize(12).fontColor(Theme.HINT);

        // 货架列表
        this.sectionTitle('货架列表');
        if (this.state.shelfLayout) {
          if (this.state.shelfLayout.shelves.length === 0) {
            Text('暂无货架。').fontColor(Theme.HINT);
          }
          ForEach(this.state.shelfLayout.shelves, (shelf: Shelf) => {
            this.shelfRow(shelf);
          }, (shelf: Shelf): string => shelf.id);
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
