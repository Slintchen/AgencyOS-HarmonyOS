import { common } from '@kit.AbilityKit';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { ServerScreen } from './ServerScreen';
import { normalize, sameOrigin, external } from '../host/Origin';
import { intercept } from '../host/Assets';
import { chooseFiles } from '../host/Picker';
import { Saver } from '../host/Save';
import { pairOrigin } from '../host/CompanionLink';
import { PreferencesPort } from '../host/PreferencesPort';
import { NetworkMonitor } from '../host/NetworkMonitor';
import { TableWindow } from '../host/TableWindow';
import { feedback } from '../host/Haptics';

const USB: string = 'http://127.0.0.1:5378';
PersistentStorage.persistProp('server', '');

@Entry
@Component
struct Index {
  @StorageLink('server') saved: string = '';
  @StorageProp('active') @Watch('activity') active: boolean = true;
  @StorageLink('pairLink') @Watch('deliverPair') pairLink: string = '';
  @State private textZoom: number = 100;
  private port: PreferencesPort = new PreferencesPort();
  private network: NetworkMonitor = new NetworkMonitor();
  private table?: TableWindow;
  private ready: boolean = false;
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
    this.table?.foreground(this.active);
    if (!this.attached || !this.origin) return;
    try {
      if (this.active) {
        this.controller.onActive();
        this.controller.runJavaScript("window.dispatchEvent(new Event('agency:resume'))").catch(() => {});
        this.deliverPair();
      } else {
        this.controller.onInactive();
      }
    } catch {
      // A late lifecycle event can race a renderer exit or a server change.
    }
  }

  private notice(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message });
    } catch {
      // The window may have closed while ArkWeb was handling the request.
    }
  }

  private async deliverPair(): Promise<void> {
    if (!this.pairLink || !this.ready || !this.active || !this.origin) return;
    const link = this.pairLink;
    this.pairLink = '';
    const target = pairOrigin(link, this.debug);
    if (!target || target !== this.origin) {
      this.notice(target ? '请先切换到与电脑相同的服务器，再重新扫码' : '副屏码无效或已过期，请重新扫码');
      return;
    }
    const page = this.controller;
    try {
      const accepted = await page.runJavaScript('(()=>{if(window!==window.top||location.origin!==' +
        JSON.stringify(target) + "||document.readyState!=='complete'||!document.documentElement.classList.contains('agency-harmony')" +
        "||!document.getElementById('root'))return false;window.__agencyPairLink=" + JSON.stringify(link) +
        ";window.dispatchEvent(new Event('agency:pair-link'));return true})()");
      if (accepted === 'true') return;
    } catch {
      // A navigation can replace the document after onPageEnd.
    }
    if (page === this.controller && this.origin) {
      this.notice('页面已更换，请重新扫码或在首页粘贴副屏码');
    }
  }

  private preference(value: string): void {
    if (value === 'font:100' || value === 'font:110' || value === 'font:120') {
      this.textZoom = Number(value.substring(5));
    } else if (value === 'success' || value === 'failure') {
      if (this.active) feedback(value === 'success');
    } else {
      this.table?.command(value);
    }
  }

  private resetDocument(): void {
    this.ready = false;
    this.port.close();
    this.table?.command('release');
    this.table?.command('system');
  }

  private pageLoaded(url: string): void {
    if (!this.attached || !sameOrigin(this.origin, url)) return;
    this.ready = true;
    this.port.attach(this.controller, this.origin, (value: string) => this.preference(value));
    this.deliverPair();
  }

  private connect(raw: string): void {
    const address = normalize(raw, this.debug);
    if (!address) return;
    this.last = address;
    this.saved = address === USB ? '' : address;
    this.failed = false;
    this.progress = 0;
    this.controller = new webview.WebviewController();
    this.table = new TableWindow(this.ability());
    this.table.foreground(this.active);
    this.network.start(() => {
      if (!this.ready || !this.active || !this.origin) return;
      try {
        this.controller.runJavaScript("window.dispatchEvent(new Event('agency:network-restored'))").catch(() => {});
      } catch {
        // Ignore a late network event during a page transition.
      }
    });
    if (this.debug) webview.WebviewController.setWebDebuggingAccess(address === USB);
    this.origin = address;
  }

  private disposePage(): void {
    this.resetDocument();
    this.network.close();
    this.table?.close();
    this.table = undefined;
    this.textZoom = 100;
    this.pairLink = '';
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
            this.notice('无法打开此链接');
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
          .textZoomRatio(this.textZoom)
          .onControllerAttached(() => { this.attached = true; })
          .onPageBegin(() => this.resetDocument())
          .onPageEnd((event) => this.pageLoaded(event.url))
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
