import { normalize } from '../host/Origin';

const PRIMARY: string = 'https://trpg.agencyos.ink';
const SECONDARY: string = 'https://trpg.farstar.live';
const USB: string = 'http://127.0.0.1:5378';

const PAPER: string = '#F8F6EF';
const SURFACE: string = '#FFFEF9';
const INK: string = '#172F28';
const MUTED: string = '#52665E';
const RULE: string = '#BBC9BE';
const GREEN: string = '#174C3C';
const SEAL: string = '#A03629';

@Component
export struct ServerScreen {
  @Prop @Watch('resetAddress') current: string = '';
  @Prop debug: boolean = false;
  onConnect: (origin: string) => void = () => {};

  @State private address: string = '';
  @State private invalid: boolean = false;
  @State private editing: boolean = false;
  private input: TextInputController = new TextInputController();
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.resetAddress();
  }

  private resetAddress(): void {
    this.address = this.current === PRIMARY || this.current === SECONDARY || this.current === USB ? '' : this.current;
    this.invalid = false;
  }

  private connect(raw: string): void {
    const origin = normalize(raw, this.debug);
    this.invalid = origin === '';
    if (this.invalid) {
      return;
    }
    this.input.stopEditing();
    this.onConnect(origin);
  }

  @Builder
  private heading() {
    Row({ space: 10 }) {
      Image($r('app.media.brand'))
        .width(38)
        .height(38)
        .objectFit(ImageFit.Contain)
        .accessibilityLevel('no')
      Text('AgencyOS')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor(GREEN)
        .letterSpacing(1)
        .layoutWeight(1)
      Text('鸿蒙版')
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .letterSpacing(1)
        .fontColor(SEAL)
        .padding({ left: 7, right: 6, top: 3, bottom: 3 })
        .border({ width: 1.5, color: SEAL, radius: 4 })
    }
    .width('100%')

    Text('选择服务器')
      .fontSize(28)
      .fontWeight(FontWeight.Bold)
      .fontColor(INK)
      .margin({ top: 22, bottom: 8 })
  }

  @Builder
  private preset(label: string, origin: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(this.current === origin ? `${label}  ·  当前` : label)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(origin === PRIMARY ? SURFACE : (origin === USB ? SEAL : INK))
          Text(origin.startsWith('https://') ? origin.substring(8) : origin)
            .fontSize(14)
            .fontColor(origin === PRIMARY ? '#DFEEE4' : MUTED)
            .wordBreak(WordBreak.BREAK_ALL)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('→')
          .fontSize(22)
          .fontColor(origin === PRIMARY ? SURFACE : (origin === USB ? SEAL : GREEN))
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor(origin === PRIMARY ? GREEN : SURFACE)
    .border({ width: 1, radius: 14, color: origin === PRIMARY ? GREEN : (origin === USB ? SEAL : RULE) })
    .margin({ top: 10 })
    .accessibilityText(`连接${label}${this.current === origin ? '，当前服务器' : ''}，${origin}`)
    .onClick(() => this.connect(origin))
  }

  @Builder
  private customServer() {
    Text(this.address !== '' && this.address === this.current ? '自托管服务器  ·  当前' : '自托管服务器')
      .fontSize(16)
      .fontWeight(FontWeight.Bold)
      .fontColor(INK)
      .margin({ top: 28, bottom: 10 })
    TextInput({ text: this.address, placeholder: 'https://', controller: this.input })
      .type(InputType.URL)
      .enterKeyType(EnterKeyType.Go)
      .enableAutoFill(false)
      .accessibilityText('自托管服务器地址')
      .width('100%')
      .height(52)
      .padding({ left: 14, right: 14 })
      .fontSize(16)
      .fontColor(INK)
      .placeholderColor(MUTED)
      .caretColor(GREEN)
      .backgroundColor(SURFACE)
      .border({ width: 1, radius: 12, color: this.invalid ? SEAL : (this.editing ? GREEN : RULE) })
      .onEditChange((editing: boolean) => {
        this.editing = editing;
      })
      .onChange((value: string) => {
        this.address = value;
        this.invalid = false;
      })
      .onSubmit(() => this.connect(this.address))
    if (this.invalid) {
      Text('请输入完整的 HTTPS 服务器地址，不含路径、查询参数或账号信息。')
        .fontSize(14)
        .fontColor(SEAL)
        .margin({ top: 8 })
        .onAreaChange((before: Area, after: Area) => {
          if (before.height !== after.height) {
            this.scroller.scrollEdge(Edge.Bottom);
          }
        })
    }
    Button({ type: ButtonType.Normal }) {
      Text('连接自托管服务器')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .textAlign(TextAlign.Center)
        .fontColor(GREEN)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding(12)
    .margin({ top: 10 })
    .backgroundColor(SURFACE)
    .border({ width: 1, radius: 12, color: GREEN })
    .onClick(() => this.connect(this.address))
  }

  build() {
    Scroll(this.scroller) {
      Column() {
        this.heading()
        this.preset('默认服务器', PRIMARY)
        this.preset('备用服务器', SECONDARY)
        if (this.debug) {
          this.preset('USB 测试服', USB)
        }
        this.customServer()
      }
      .width('100%')
      .constraintSize({ maxWidth: 496 })
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 20, right: 20, top: 28, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Center)
    .scrollBar(BarState.Auto)
    .backgroundColor(PAPER)
  }
}
