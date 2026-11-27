// 全局主题样式常量：统一配色、字号、圆角等，保证视觉一致。
export class Theme {
  // 品牌主色（深绿，取自驿站地图/原 UI 的 #0F5345）
  static readonly PRIMARY = '#0F5345';
  // 辅助绿
  static readonly ACCENT = '#16775E';
  // 浅绿底
  static readonly LIGHT = '#F2F7F5';
  // 路线高亮色
  static readonly ROUTE = '#16775E';
  // 通道底色
  static readonly AISLE = '#C7D9D3';
  // 危险/丢弃红
  static readonly DANGER = '#8C372D';
  // 危险操作的浅色底（删除/丢弃按钮背景）
  static readonly DANGER_SOFT = '#FBEAE7';
  // 提示文字
  static readonly HINT = '#365E55';
  // 白色卡片
  static readonly CARD = '#FFFFFF';

  // 圆角
  static readonly RADIUS = 14;
  // 页面左右留白
  static readonly PADDING = 16;
}
