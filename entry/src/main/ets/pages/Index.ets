import { common } from '@kit.AbilityKit';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { ServerScreen } from './ServerScreen';
import { normalize, sameOrigin, external } from '../host/Origin';
import { intercept } from '../host/Assets';
import { chooseFiles } from '../host/Picker';
import { Saver } from '../host/Save';

const USB: string = 'http://127.0.0.1:5378';
PersistentStorage.persistProp('server', '');

@Entry
@Component
struct Index {
  @StorageLink('server') saved: string = '';
  @StorageProp('active') @Watch('activity') active: boolean = true;
  @State private origin: string = '';
  @State private last: string = '';
  @State private failed: boolean = false;
  @State private progress: number = 0;
  private controller: webview.WebviewController = new webview.WebviewController();
  private saver: Saver = new Saver();
  private fullscreen?: FullScreenExitHandler;
  private busy: boolean = false;
  private debug: boolean = false;
  private attached: boolean = false;

  private ability(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.debug = this.ability().applicationInfo.debug;
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    const address = normalize(this.saved, false);
    if (address) this.connect(address);
  }

  aboutToDisappear(): void {
    this.disposePage();
  }

  private activity(): void {
    if (!this.attached || !this.origin) return;
    try {
      if (this.active) {
        this.controller.onActive();
        this.controller.runJavaScript("window.dispatchEvent(new Event('agency:resume'))").catch(() => {});
      } else {
        this.controller.onInactive();
      }
    } catch {
      // A late lifecycle event can race a renderer exit or a server change.
    }
  }

  private connect(raw: string): void {
    const address = normalize(raw, this.debug);
    if (!address) return;
    this.last = address;
    this.saved = address === USB ? '' : address;
    this.failed = false;
    this.progress = 0;
    this.controller = new webview.WebviewController();
    if (this.debug) webview.WebviewController.setWebDebuggingAccess(address === USB);
    this.origin = address;
  }

  private disposePage(): void {
    if (this.debug && this.origin === USB) webview.WebviewController.setWebDebuggingAccess(false);
    this.saver.dispose();
    this.attached = false;
    this.fullscreen = undefined;
    this.busy = false;
    this.origin = '';
  }

  private choose(): void {
    this.disposePage();
    this.saved = '';
    this.failed = false;
  }

  private switchServer(): void {
    this.getUIContext().showAlertDialog({
      title: '切换服务器？',
      message: '未保存的编辑会丢失。切服不会注销账号，需要注销请先在“我的”中退出登录。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '切换', action: () => this.choose() }
    });
  }

  private navigate(request: WebResourceRequest): boolean {
    if (!request.isMainFrame()) return false;
    const url = request.getRequestUrl();
    if (url === this.origin + '/__android__/server') {
      this.switchServer();
      return true;
    }
    if (sameOrigin(this.origin, url)) return false;
    if (request.isRequestGesture() && external(url)) {
      this.getUIContext().showAlertDialog({
        title: '在外部应用打开链接？', message: url.split('/')[2],
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '打开', action: () => {
          this.ability().openLink(url).catch(() => {
            this.getUIContext().getPromptAction().showToast({ message: '无法打开此链接' });
          });
        } }
      });
    }
    return true;
  }

  onBackPress(): boolean {
    if (this.failed) {
      this.choose();
      return true;
    }
    if (!this.origin) return false;
    if (this.fullscreen) {
      this.fullscreen.exitFullScreen();
    } else if (!this.busy && this.attached) {
      this.goBack(this.controller);
    } else if (!this.attached) {
      this.switchServer();
    }
    return true;
  }

  private async goBack(page: webview.WebviewController): Promise<void> {
    this.busy = true;
    try {
      const closed = await page.runJavaScript("typeof window.__agencyAndroidBack==='function' && window.__agencyAndroidBack()");
      if (page !== this.controller || !this.origin || closed === 'true') return;
      if (page.accessBackward()) {
        page.backward();
        return;
      }
      this.getUIContext().showAlertDialog({
        title: 'AgencyOS', message: this.origin,
        buttons: [
          { value: '留在这里', action: () => {} },
          { value: '切换服务器', action: () => this.switchServer() },
          { value: '回到后台', action: () => { this.ability().moveAbilityToBackground().catch(() => {}); } }
        ]
      });
    } catch {
      if (page === this.controller && this.origin) this.switchServer();
    } finally {
      if (page === this.controller) this.busy = false;
    }
  }

  private failure(): void {
    if (!this.origin) return;
    this.disposePage();
    this.failed = true;
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.failed) {
        Column({ space: 18 }) {
          Text('团桌页面未能打开').fontSize(22).fontWeight(FontWeight.Bold)
          Text(this.last).fontColor('#52665E')
          Button('重新打开').backgroundColor('#174C3C').onClick(() => this.connect(this.last))
          Button('换服务器').backgroundColor('#52665E').onClick(() => this.choose())
        }.height('100%').justifyContent(FlexAlign.Center)
      } else if (!this.origin) {
        ServerScreen({ current: this.last, debug: this.debug, onConnect: (value: string) => this.connect(value) })
      } else {
        Web({ src: this.origin + '/mobile', controller: this.controller })
          .width('100%').height('100%')
          .javaScriptAccess(true).domStorageAccess(true).fileAccess(false).mixedMode(MixedMode.None)
          .keyboardAvoidMode(WebKeyboardAvoidMode.RETURN_TO_UICONTEXT)
          .onControllerAttached(() => { this.attached = true; })
          .onOverrideUrlLoading((request) => this.navigate(request))
          // SDK 26 documents null as network pass-through but omits it from the callback type.
          .onInterceptRequest((event) => intercept(this.origin, event.request) as WebResourceResponse)
          .onPrompt((event) => {
            if (!event.message.startsWith('agency-save:')) return false;
            if (!sameOrigin(this.origin, event.url)) {
              event.result.handleCancel();
              return true;
            }
            return this.saver.handle(this.ability(), event.message, event.result);
          })
          .onShowFileSelector((event) => chooseFiles(this.ability(), event.fileSelector, event.result))
          .onProgressChange((event) => { this.progress = event.newProgress; })
          .onFullScreenEnter((event) => { this.fullscreen = event.handler; })
          .onFullScreenExit(() => { this.fullscreen = undefined; })
          .onRenderExited(() => this.failure())
          .onErrorReceive((event) => { if (event.request.isMainFrame()) this.failure(); })
        if (this.progress < 100) {
          Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
            .color('#A03629').width('100%').height(3).hitTestBehavior(HitTestMode.None)
        }
      }
    }.width('100%').height('100%').backgroundColor('#F8F6EF')
  }
}
