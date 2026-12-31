import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo, picker } from '@kit.CoreFileKit';

const PREFIX = 'agency-save:';
const MAX_SIZE = 64 * 1024 * 1024;
const MAX_CHUNK = 32768;
const MAX_ENCODED = Math.ceil(MAX_CHUNK / 3) * 4;

interface SaveMessage {
  op: string;
  name?: string;
  size?: number;
  data?: string;
}

function reply(result: JsResult, status: string): boolean {
  try {
    result.handlePromptConfirm(status);
    return true;
  } catch {
    // The Web component may already be gone.
    return false;
  }
}

function notify(context: common.UIAbilityContext, message: string): void {
  try {
    context.windowStage.getMainWindowSync().getUIContext().getPromptAction().showToast({ message });
  } catch {
    // The window can disappear after I/O. A toast must not change the save result.
  }
}

class Transfer {
  file?: fileIo.File;
  pending?: JsResult;
  remaining: number = 0;

  discard(): void {
    const file = this.file;
    this.file = undefined;
    if (!file) {
      return;
    }
    // Clear partial contents where supported. Never unlink a user-selected document.
    try {
      fileIo.truncateSync(file.fd, 0);
    } catch {
      // Some document providers do not support truncation.
    }
    try {
      fileIo.closeSync(file);
    } catch {
      // The descriptor may already be invalid.
    }
  }
}

export class Saver {
  private current?: Transfer;
  private base64: util.Base64Helper = new util.Base64Helper();

  handle(context: common.UIAbilityContext, message: string, result: JsResult): boolean {
    if (!message.startsWith(PREFIX)) {
      return false;
    }
    try {
      if (message.length > MAX_ENCODED + 1024) {
        throw new Error('Oversized save message');
      }
      const request = JSON.parse(message.substring(PREFIX.length)) as SaveMessage;
      if (request.op === 'abort') {
        this.dispose();
        reply(result, 'ok');
        return true;
      }
      if (request.op === 'start' && !this.current) {
        this.current = new Transfer();
      } else if (request.op === 'start' || !this.current || this.current.pending) {
        reply(result, 'error');
        return true;
      }
      const transfer = this.current;
      transfer.pending = result;
      this.process(context, request, transfer);
    } catch {
      this.dispose();
      reply(result, 'error');
    }
    return true;
  }

  dispose(): void {
    const transfer = this.current;
    this.current = undefined;
    if (!transfer) {
      return;
    }
    if (transfer.pending) {
      // Let the outstanding I/O finish before closing its descriptor.
      const result = transfer.pending;
      transfer.pending = undefined;
      reply(result, 'error');
    } else {
      transfer.discard();
    }
  }

  private async process(context: common.UIAbilityContext, request: SaveMessage, transfer: Transfer): Promise<void> {
    let status = 'error';
    try {
      if (request.op === 'start') {
        status = await this.start(context, request, transfer);
      } else if (request.op === 'chunk' && typeof request.data === 'string') {
        status = await this.writeChunk(request.data, transfer) ? 'ok' : 'error';
      } else if (request.op === 'end' && transfer.file && transfer.remaining === 0) {
        const file = transfer.file;
        transfer.file = undefined;
        await fileIo.close(file);
        status = 'ok';
      }
    } catch {
      status = 'error';
    }
    const result = transfer.pending;
    transfer.pending = undefined;
    if (this.current !== transfer || !result) {
      transfer.discard();
      return;
    }
    if (status !== 'ok' || request.op === 'end') {
      this.current = undefined;
      transfer.discard();
    }
    if (status === 'cancel') {
      notify(context, '已取消保存');
    } else if (request.op === 'end' && status === 'ok') {
      notify(context, '文件已保存');
    }
    if (!reply(result, status) && this.current === transfer) {
      this.dispose();
    }
  }

  private async start(context: common.UIAbilityContext, request: SaveMessage, transfer: Transfer): Promise<string> {
    const size = request.size;
    const name = request.name;
    if (typeof size !== 'number' || !Number.isInteger(size) || size <= 0 || size > MAX_SIZE ||
      typeof name !== 'string' || name.length > 240 || !name.trim() || /^\.{1,2}$/.test(name.trim()) ||
      /[\\/\x00-\x1f\x7f]/.test(name)) {
      return 'error';
    }
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [name.trim().replace(/[:*?"<>|]/g, '_')];
    let uris: string[];
    try {
      uris = await new picker.DocumentViewPicker(context).save(options);
    } catch {
      return 'picker-error';
    }
    if (this.current !== transfer) return 'error';
    if (!uris.length) return 'cancel';
    if (uris.length !== 1 || !uris[0]) return 'open-error';
    try {
      transfer.file = await fileIo.open(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    } catch {
      return 'open-error';
    }
    transfer.remaining = size;
    return 'ok';
  }

  private async writeChunk(data: string, transfer: Transfer): Promise<boolean> {
    const file = transfer.file;
    if (!file || !data.length || data.length > MAX_ENCODED || data.length % 4 !== 0 ||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(data)) {
      return false;
    }
    const bytes = this.base64.decodeSync(data);
    if (!bytes.length || bytes.length > MAX_CHUNK || bytes.length > transfer.remaining ||
      this.base64.encodeToStringSync(bytes) !== data) {
      return false;
    }
    let offset = 0;
    while (offset < bytes.length) {
      if (this.current !== transfer) {
        return false;
      }
      const buffer = bytes.buffer.slice(bytes.byteOffset + offset, bytes.byteOffset + bytes.length);
      const written = await fileIo.write(file.fd, buffer);
      if (written <= 0 || written > buffer.byteLength) {
        return false;
      }
      offset += written;
      transfer.remaining -= written;
    }
    return true;
  }
}
