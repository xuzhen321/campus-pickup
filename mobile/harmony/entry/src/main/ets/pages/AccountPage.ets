import { AppState } from '../AppState';
import { Theme } from '../Theme';

// 账号与设置页面：修改密码、退出登录（ComponentV2 风格）
@ComponentV2
export struct AccountPage {
  @Require @Param state: AppState;

  @Builder
  sectionTitle(title: string) {
    Text(title).fontSize(14).fontColor(Theme.HINT).margin({ top: 4 });
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // 账号信息卡片
        Column({ space: 6 }) {
          Text(this.state.account?.username ?? '').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY);
          Text(this.state.account?.role === 'admin' ? '管理员账号' : '普通用户')
            .fontSize(13).fontColor(Theme.HINT);
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(16)
        .backgroundColor(Theme.CARD)
        .borderRadius(Theme.RADIUS);

        // 修改密码
        if (!this.state.changing) {
          Button('修改密码', { type: ButtonType.Normal }).width('100%').height(48)
            .backgroundColor(Theme.CARD).fontColor(Theme.ACCENT).fontSize(15)
            .borderRadius(Theme.RADIUS).borderWidth(1).borderColor('#DCE7E3')
            .onClick(() => { this.state.changing = true; });
        } else {
          this.sectionTitle('当前密码');
          TextInput({ text: this.state.currentPassword, placeholder: '当前密码' })
            .type(InputType.Password).height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
            .onChange((value: string) => { this.state.currentPassword = value; });
          this.sectionTitle('新密码（至少 8 位）');
          TextInput({ text: this.state.newPassword, placeholder: '新密码（至少 8 位）' })
            .type(InputType.Password).height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
            .onChange((value: string) => { this.state.newPassword = value; });
          Button('保存新密码').width('100%').height(48)
            .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS)
            .onClick(() => { this.state.changePassword(); });
        }

        // 退出登录
        Button('退出登录').width('100%').height(48)
          .backgroundColor(Theme.DANGER).borderRadius(Theme.RADIUS)
          .onClick(() => { this.state.logout(); });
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
