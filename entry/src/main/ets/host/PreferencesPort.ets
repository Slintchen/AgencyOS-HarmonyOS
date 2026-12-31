import { webview } from '@kit.ArkWeb';
import { sameOrigin } from './Origin';

const COMMANDS: string[] = [
  'awake', 'release', 'system', 'landscape', 'portrait',
  'font:100', 'font:110', 'font:120', 'success', 'failure'
];

function atOrigin(page: webview.WebviewController, origin: string): boolean {
  try {
    return sameOrigin(origin, page.getUrl());
  } catch {
    return false;
  }
}

function closePort(port: webview.WebMessagePort): void {
  try {
    port.close();
  } catch {
    // ArkWeb may already have discarded the document.
  }
}

export class PreferencesPort {
  private channel?: webview.WebMessagePort;

  attach(page: webview.WebviewController, origin: string, receive: (value: string) => void): void {
    this.close();
    if (!atOrigin(page, origin)) return;

    let pair: webview.WebMessagePort[] = [];
    try {
      pair = page.createWebMessagePorts();
      const local = pair[0];
      this.channel = local;
      local.onMessageEvent((value: webview.WebMessage) => {
        if (this.channel !== local || typeof value !== 'string' || !COMMANDS.includes(value)) return;
        if (!atOrigin(page, origin)) {
          this.close();
          return;
        }
        receive(value);
      });
      // Transfer only the peer to the top document at the selected server.
      page.postMessage('agency:preferences', [pair[1]], origin);
    } catch {
      this.close();
      if (pair.length > 1) closePort(pair[1]);
    }
  }

  close(): void {
    const local = this.channel;
    // Invalidate queued callbacks before attempting native teardown.
    this.channel = undefined;
    if (local) closePort(local);
  }
}
