import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';

// Run the actual ArkTS policy, without DevEco, network access or generated files.
const source = await readFile(new URL('../entry/src/main/ets/host/Origin.ets', import.meta.url), 'utf8');
const { normalize, sameOrigin, external } = await import(
  `data:text/javascript;charset=utf-8,${encodeURIComponent(stripTypeScriptTypes(source))}`
);

const site = 'https://example.org';
const local = 'http://127.0.0.1:5378';
const label = 'a'.repeat(63);
const maxHost = `${label}.${label}.${label}.${'b'.repeat(61)}`;

test('canonical HTTPS origins agree with the browser, with and without debug', () => {
  for (const raw of ['HTTPS://EXAMPLE.ORG:443/', site, 'https://localhost:1', 'https://my-server.example:65535/',
    'https://0.0.0.0', 'https://255.255.255.255:443', 'https://192.168.1.1:8443', `https://${maxHost}`]) {
    const expected = new URL(raw).origin;
    assert.equal(normalize(raw, false), expected, raw);
    assert.equal(normalize(raw, true), expected, raw);
    assert.equal(sameOrigin(expected, raw), true, raw);
    assert.equal(external(raw), true, raw);
  }
});

test('only the exact debug loopback origin admits HTTP; never forward it externally', () => {
  for (const raw of [local, `${local}/`]) {
    assert.equal(normalize(raw, true), local);
    assert.equal(normalize(raw, false), '');
    assert.equal(external(raw), false);
  }
  const page = `${local}/room/7?lang=zh#chat`;
  assert.equal(normalize(page, true), '');
  assert.equal(sameOrigin(local, page), true);
  assert.equal(sameOrigin(site, page), false);
  assert.equal(sameOrigin(local, 'https://127.0.0.1:5378'), false);
  assert.equal(external(page), false);
});

test('navigation allows URL suffixes that server settings reject', () => {
  for (const suffix of ['?', '#', '/?x=1', '/#fragment', '/table', '//', '/../', '/房间?name=A%20B#桌',
    '?next=https://other.org', '/user@example.org']) {
    const url = `HTTPS://EXAMPLE.ORG:443${suffix}`;
    assert.equal(normalize(url, true), '', url);
    assert.equal(sameOrigin(site, url), true, url);
    assert.equal(external(url), true, url);
  }
});

test('compare canonical scheme, host and effective port, not a string prefix', () => {
  for (const url of ['https://sub.example.org', `${site}.other`, `${site}:8443/path`, `https://other.org/?next=${site}`]) {
    assert.equal(sameOrigin(site, url), false, url);
    assert.equal(external(url), true, url);
  }
  assert.equal(sameOrigin('', ''), false);
  assert.equal(sameOrigin('', 'invalid'), false);
  assert.equal(sameOrigin(`${site}:8443`, site), false);
  assert.equal(sameOrigin(`${site}:8443`, `${site}:8443/path`), true);
});

test('malformed or ambiguous addresses fail closed in every context', () => {
  const invalid = [
    '', ' ', '/relative', '//example.org', 'https:example.org', 'https:///example.org', 'https:////example.org',
    'file:///table', 'javascript:void(0)', 'http://example.org', 'http://127.0.0.1', 'http://localhost:5378',
    'http://127.0.0.1:5379', 'http://127.0.0.1:05378', 'http://127.1:5378', `${local}.example.org`,
    'https://user:pass@example.org', 'https://@example.org', `${site}@other.org`, 'https://ex%61mple.org',
    ` ${site}`, `${site} `, `${site}\\other`, `${site}/a\\b`, `${site}/%5Cfoo`, `${site}/%0a`, `${site}/%7f`,
    `${site}/%zz`, `${site}/%`, `${site}/\n`, `${site}/\u202e`, `${site}/\u200b`, `${site}/\u0000`,
    ...['', '0', '-1', '+1', '0443', '65536', '99999999999', '443:443', '４４３'].map(port => `${site}:${port}`),
    ...['[::1]', '.org', 'example.org.', 'a..org', '-a.org', 'a-.org', 'a_b.org', '例子.测试', 'K.example',
      'example。org', 'ｅxample.org', 'xn--a.example', `${label}a.org`, `${maxHost}b`, '256.1.1.1', '127.0.1',
      '0177.0.0.1', '0x7f.0.0.1', '2130706433', '0x7f000001', 'example.1', 'example.0x'].map(host => `https://${host}`),
  ];
  for (const url of invalid) {
    assert.equal(normalize(url, true), '', url);
    assert.equal(sameOrigin(site, url), false, url);
    assert.equal(sameOrigin(local, url), false, url);
    assert.equal(external(url), false, url);
  }
});
