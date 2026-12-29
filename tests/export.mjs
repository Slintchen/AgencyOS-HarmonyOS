import assert from 'node:assert/strict';
import test from 'node:test';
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

test('cancellation is silent and a subsequent data URL uses the default name', async t => {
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
  });
}
