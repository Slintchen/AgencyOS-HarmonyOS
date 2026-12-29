const maxBytes = 64 * 1024 * 1024;
const chunkBytes = 32768;
let saving = false;

type SaveCommand =
  | { op: 'start'; name: string; size: number }
  | { op: 'chunk'; data: string }
  | { op: 'end' | 'abort' };

function send(command: SaveCommand) {
  return window.prompt('agency-save:' + JSON.stringify(command), '');
}

export async function saveToDevice(link: HTMLAnchorElement) {
  if (saving) return window.alert('请先完成上一个文件的保存。');
  const { href, download } = link;
  if (!/^(blob:|data:)/i.test(href)) return window.alert('仅支持保存本地生成的文件。');

  // The native side has one open destination, with no per-request identifier.
  saving = true;
  let opened = false;
  try {
    const response = await fetch(href, { credentials: 'omit', redirect: 'error' });
    if (!response.ok) throw new Error();
    const sizeWarning = '请使用桌面版导出空文件或大于 64 MiB 的文件。';
    if (Number(response.headers.get('content-length')) > maxBytes) return window.alert(sizeWarning);
    const blob = await response.blob();
    if (!blob.size || blob.size > maxBytes) return window.alert(sizeWarning);

    const result = send({ op: 'start', name: download || 'AgencyOS', size: blob.size });
    if (result === 'cancel') return;
    if (result !== 'ok') throw new Error();
    opened = true;
    for (let offset = 0; offset < blob.size; offset += chunkBytes) {
      const part = blob.slice(offset, offset + chunkBytes);
      const bytes = new Uint8Array(await part.arrayBuffer());
      const data = btoa(String.fromCharCode(...bytes));
      if (send({ op: 'chunk', data }) !== 'ok') throw new Error();
    }
    if (send({ op: 'end' }) !== 'ok') throw new Error();
  } catch {
    if (opened) {
      try {
        send({ op: 'abort' });
      } catch {
        // A disconnected WebView may also reject the cleanup prompt.
      }
    }
    window.alert('无法保存文件，请重试。');
  } finally {
    saving = false;
  }
}
