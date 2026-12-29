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

function reply(result: JsResult, ok: boolean): boolean {
  try {
    result.handlePromptConfirm(ok ? 'ok' : 'cancel');
    return true;
  } catch {
    // The Web component may already be gone.
    return false;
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
        reply(result, true);
        return true;
      }
      if (request.op === 'start' && !this.current) {
        this.current = new Transfer();
      } else if (request.op === 'start' || !this.current || this.current.pending) {
        reply(result, false);
        return true;
      }
      const transfer = this.current;
      transfer.pending = result;
      this.process(context, request, transfer);
    } catch {
      this.dispose();
      reply(result, false);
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
      reply(result, false);
    } else {
      transfer.discard();
    }
  }

  private async process(context: common.UIAbilityContext, request: SaveMessage, transfer: Transfer): Promise<void> {
    let ok = false;
    try {
      if (request.op === 'start') {
        ok = await this.start(context, request, transfer);
      } else if (request.op === 'chunk' && typeof request.data === 'string') {
        ok = await this.writeChunk(request.data, transfer);
      } else if (request.op === 'end' && transfer.file && transfer.remaining === 0) {
        const file = transfer.file;
        transfer.file = undefined;
        await fileIo.close(file);
        ok = true;
      }
    } catch {
      ok = false;
    }
    const result = transfer.pending;
    transfer.pending = undefined;
    if (this.current !== transfer || !result) {
      transfer.discard();
      return;
    }
    if (!ok || request.op === 'end') {
      this.current = undefined;
      transfer.discard();
    }
    if (!reply(result, ok) && this.current === transfer) {
      this.dispose();
    }
  }

  private async start(context: common.UIAbilityContext, request: SaveMessage, transfer: Transfer): Promise<boolean> {
    const size = request.size;
    const name = request.name;
    if (typeof size !== 'number' || !Number.isInteger(size) || size < 0 || size > MAX_SIZE ||
      typeof name !== 'string' || name.length > 255 || !name.trim() || /^\.{1,2}$/.test(name.trim()) ||
      /[\\/\x00-\x1f\x7f]/.test(name)) {
      return false;
    }
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [name.trim().replace(/[:*?"<>|]/g, '_')];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (this.current !== transfer || uris.length !== 1 || !uris[0]) {
      return false;
    }
    transfer.file = await fileIo.open(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    transfer.remaining = size;
    return true;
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
