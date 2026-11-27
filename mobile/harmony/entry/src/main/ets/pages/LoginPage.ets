import { AppState } from '../AppState';
import { Theme } from '../Theme';

// 登录 / 注册页面（ComponentV2 风格）
@ComponentV2
export struct LoginPage {
  @Require @Param state: AppState;

  @Builder
  brandHeader() {
    Column({ space: 6 }) {
      Text('校园驿站').fontSize(30).fontWeight(FontWeight.Bold).fontColor(Theme.PRIMARY);
      Text('取件助手 · 少走路 少排队').fontSize(14).fontColor(Theme.HINT);
    }.width('100%').margin({ bottom: 24 });
  }

  build() {
    Column({ space: 14 }) {
      this.brandHeader();

      Text(this.state.registering ? '注册普通账号' : '欢迎回来')
        .fontSize(22).fontWeight(FontWeight.Bold).width('100%');

      TextInput({ text: this.state.username, placeholder: '用户名' })
        .height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
        .onChange((value: string) => { this.state.username = value; });

      TextInput({ text: this.state.password, placeholder: this.state.registering ? '密码（至少 8 位）' : '密码' })
        .type(InputType.Password).height(48).borderRadius(Theme.RADIUS).backgroundColor(Theme.CARD)
        .onChange((value: string) => { this.state.password = value; });

      Button(this.state.registering ? '注册并登录' : '登录')
        .width('100%').height(48).fontSize(16).fontWeight(FontWeight.Medium)
        .backgroundColor(Theme.PRIMARY).borderRadius(Theme.RADIUS)
        .onClick(() => { this.state.authenticate(); });

      Button(this.state.registering ? '返回登录' : '注册新账号')
        .type(ButtonType.Normal).width('100%').height(44)
        .backgroundColor(Theme.CARD).fontColor(Theme.ACCENT)
        .borderRadius(Theme.RADIUS)
        .onClick(() => {
          this.state.registering = !this.state.registering;
          this.state.password = '';
          this.state.message = '';
        });
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .height('100%');
  }
}
