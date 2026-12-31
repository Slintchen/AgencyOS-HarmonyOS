import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { saveToDevice } from '../mobile/export/save.ts';

function bridge(t, reply = () => 'ok') {
  const commands = [];
  const alerts = [];
  globalThis.window = {
    prompt(message, fallback) {
      assert.equal(fallback, '');
      assert.match(message, /^agency-save:/);
      const command = JSON.parse(message.slice('agency-save:'.length));
      commands.push(command);
      return reply(command);
    },
    alert(message) { alerts.push(message); },
  };
  t.after(() => { delete globalThis.window; });
  return { commands, alerts };
}

const local = { href: 'data:text/plain,%E7%BA%BF%E7%B4%A2', download: '' };

test('exports the original bytes of a local blob in bounded, ordered chunks', async t => {
  const { commands, alerts } = bridge(t);
  const bytes = Buffer.alloc(65537);
  for (let i = 0; i < bytes.length; i++) bytes[i] = i % 251;
  const href = URL.createObjectURL(new Blob([bytes]));
  t.after(() => URL.revokeObjectURL(href));
  await saveToDevice({ href, download: '调查记录.zip' });
  assert.deepEqual(alerts, []);
  assert.deepEqual(commands[0], { op: 'start', name: '调查记录.zip', size: bytes.length });
  assert.deepEqual(commands.at(-1), { op: 'end' });
  const parts = commands.slice(1, -1).map(({ op, data }) => {
    assert.equal(op, 'chunk');
    return Buffer.from(data, 'base64');
  });
  assert.deepEqual(parts.map(part => part.length), [32768, 32768, 1]);
  assert.deepEqual(Buffer.concat(parts), bytes);
});

test('native cancellation needs no extra alert and a subsequent data URL uses the default name', async t => {
  let cancel = true;
  const { commands, alerts } = bridge(t, () => cancel ? 'cancel' : 'ok');
  await saveToDevice(local);
  assert.deepEqual(commands, [{ op: 'start', name: 'AgencyOS', size: 6 }]);
  cancel = false;
  await saveToDevice(local);
  assert.deepEqual(commands.slice(1), [
    { op: 'start', name: 'AgencyOS', size: 6 },
    { op: 'chunk', data: Buffer.from('线索').toString('base64') },
    { op: 'end' },
  ]);
  assert.deepEqual(alerts, []);
});

test('shared 0.4 diagnostics export keeps the txt filename and exact UTF-8 bytes', async t => {
  const { commands, alerts } = bridge(t);
  const text = 'AgencyOS 移动端版本：0.4.0\n站点：本机测试\n封面缓存：2 份，内容 12 KiB';
  const href = URL.createObjectURL(new Blob([text], { type: 'text/plain;charset=utf-8' }));
  const download = 'AgencyOS-diagnostics.txt';
  try { await saveToDevice({ href, download }); } finally { URL.revokeObjectURL(href); }
  assert.deepEqual(commands, [
    { op: 'start', name: download, size: Buffer.byteLength(text) },
    { op: 'chunk', data: Buffer.from(text).toString('base64') },
    { op: 'end' },
  ]);
  assert.deepEqual(alerts, []);
});

test('read and filename errors are actionable before opening the native picker', async t => {
  const { commands, alerts } = bridge(t);
  await saveToDevice({ ...local, download: 'a'.repeat(241) });
  t.mock.method(globalThis, 'fetch', async () => { throw new TypeError('not for display'); });
  await saveToDevice(local);
  assert.deepEqual(commands, []);
  assert.deepEqual(alerts, ['文件名过长，请缩短名称后重新导出。', '无法读取文件，请重新导出。']);
});

test('picker and destination failures are not treated as cancellations', async t => {
  const responses = ['picker-error', 'open-error', 'error'];
  const { commands, alerts } = bridge(t, () => responses.shift());
  for (let i = 0; i < 3; i++) await saveToDevice(local);
  assert.deepEqual(commands.map(c => c.op), ['start', 'start', 'start']);
  assert.deepEqual(alerts, ['无法打开系统文档选择器，请重试。', '无法写入，请重新选择保存位置。', '无法开始保存，请重试。']);
});

test('nonlocal downloads never fetch, click, or open the picker', async t => {
  const { commands, alerts } = bridge(t);
  const fetch = t.mock.method(globalThis, 'fetch', async () => new Response('remote'));
  const click = t.mock.fn();
  const urls = ['https://example.org/file', '/api/file', 'file:///tmp/file', 'javascript:void(0)'];
  for (const href of urls) await saveToDevice({ href, click });
  assert.equal(fetch.mock.callCount(), 0);
  assert.equal(click.mock.callCount(), 0);
  assert.equal(alerts.length, urls.length);
  assert.deepEqual(commands, []);
});

test('rejects empty and oversized files before the picker, accepts exactly 64 MiB', async t => {
  const { commands, alerts } = bridge(t, () => 'cancel');
  const limit = 64 * 1024 * 1024;
  let size;
  t.mock.method(globalThis, 'fetch', async () => ({
    ok: true, headers: new Headers(), blob: async () => ({ size }),
  }));
  for (size of [0, limit + 1, limit]) await saveToDevice(local);
  assert.deepEqual(commands, [{ op: 'start', name: 'AgencyOS', size: limit }]);
  assert.equal(alerts.length, 2);
  for (const message of alerts) assert.match(message, /64 MiB/);
});

test('a second request cannot interleave with an active save', async t => {
  const { commands, alerts } = bridge(t);
  await Promise.all([saveToDevice(local), saveToDevice(local)]);
  assert.deepEqual(commands.map(c => c.op), ['start', 'chunk', 'end']);
  assert.equal(alerts.length, 1);
  assert.match(alerts[0], /上一个/);
});

for (const failure of ['start', 'chunk', 'end']) {
  test(`rejected ${failure} stops the transfer and aborts only an opened destination`, async t => {
    const { commands, alerts } = bridge(t, ({ op }) => op === failure ? null : 'ok');
    await saveToDevice(local);
    const expected = {
      start: ['start'], chunk: ['start', 'chunk', 'abort'], end: ['start', 'chunk', 'end', 'abort'],
    };
    assert.deepEqual(commands.map(c => c.op), expected[failure]);
    assert.equal(alerts.length, 1);
    assert.match(alerts[0], failure === 'start' ? /无法开始保存/ : /文件可能不完整/);
  });
}

// Exercise the real ArkTS state machine with in-memory kit adapters, without a device.
const source = await readFile(new URL('../entry/src/main/ets/host/Save.ets', import.meta.url), 'utf8');
const native = stripTypeScriptTypes(source.replace(/^import .*$/gm, '').replace('export class Saver', 'class Saver'));
function host() {
  const events = [];
  const context = { windowStage: { getMainWindowSync: () => ({ getUIContext: () => ({
    getPromptAction: () => ({ showToast: ({ message }) => events.push(message) }),
  }) }) } };
  const picker = {
    DocumentSaveOptions: class {},
    DocumentViewPicker: class {
      save({ newFileNames }) { events.push(newFileNames[0]); return ['picked']; }
    },
  };
  const fileIo = {
    OpenMode: { WRITE_ONLY: 1, TRUNC: 2 },
    open: () => ({ fd: 3 }),
    write: (_fd, data) => { events.push(Buffer.from(data).toString()); return data.byteLength; },
    close: () => events.push('close'),
    truncateSync: () => events.push('truncate'),
    closeSync: () => events.push('discard'),
  };
  const util = { Base64Helper: class {
    decodeSync(data) { return Buffer.from(data, 'base64'); }
    encodeToStringSync(data) { return data.toString('base64'); }
  } };
  const saver = runInNewContext(native + '\nnew Saver()', { picker, fileIo, util });
  const send = command => new Promise(resolve => {
    saver.handle(context, 'agency-save:' + JSON.stringify(command), { handlePromptConfirm: resolve });
  });
  return { send, events, fileIo, picker };
}

const start = { op: 'start', name: 'AgencyOS-diagnostics.txt', size: 6 };
const chunk = { op: 'chunk', data: Buffer.from('诊断').toString('base64') };

test('native success is announced once, after close; premature end clears incomplete output', async () => {
  const { send, events } = host();
  assert.equal(await send(start), 'ok');
  assert.equal(await send({ op: 'end' }), 'error');
  assert.deepEqual(events, [start.name, 'truncate', 'discard']);
  events.length = 0;
  assert.equal(await send(start), 'ok');
  assert.equal(await send(chunk), 'ok');
  assert.equal(await send({ op: 'end' }), 'ok');
  assert.deepEqual(events, [start.name, '诊断', 'close', '文件已保存']);
});

test('native bounds, cancellation, picker failure and open failure give distinct results', async () => {
  const { send, events, fileIo, picker } = host();
  for (const patch of [{ size: 0 }, { size: 64 * 1024 * 1024 + 1 }, { name: 'a'.repeat(241) }]) {
    assert.equal(await send({ ...start, ...patch }), 'error');
  }
  assert.deepEqual(events, []);
  const fail = () => { throw new Error('provider unavailable'); };
  fileIo.open = fail;
  assert.equal(await send(start), 'open-error');
  picker.DocumentViewPicker.prototype.save = fail;
  assert.equal(await send(start), 'picker-error');
  picker.DocumentViewPicker.prototype.save = () => [];
  assert.equal(await send(start), 'cancel');
  assert.deepEqual(events, [start.name, '已取消保存']);
});

test('native write and close failures never announce success', async () => {
  for (const op of ['write', 'close']) {
    const { send, events, fileIo } = host();
    fileIo[op] = async () => { throw new Error('unavailable'); };
    assert.equal(await send(start), 'ok');
    if (op === 'write') {
      assert.equal(await send(chunk), 'error');
      assert.deepEqual(events, [start.name, 'truncate', 'discard']);
    } else {
      assert.equal(await send(chunk), 'ok');
      assert.equal(await send({ op: 'end' }), 'error');
      assert.deepEqual(events, [start.name, '诊断']);
    }
  }
});
