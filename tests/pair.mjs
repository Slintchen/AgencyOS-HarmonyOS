import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';

// Load both production policies in memory, without a device or an ArkWeb build.
async function moduleUrl(name, originUrl = '') {
  const path = new URL(`../entry/src/main/ets/host/${name}.ets`, import.meta.url);
  const source = (await readFile(path, 'utf8')).replace("'./Origin'", JSON.stringify(originUrl));
  return `data:text/javascript;charset=utf-8,${encodeURIComponent(stripTypeScriptTypes(source))}`;
}
const { pairOrigin } = await import(await moduleUrl('CompanionLink', await moduleUrl('Origin')));

const now = 1798737400;
const site = 'https://example.org:8443';
const usb = 'http://127.0.0.1:5378';
const branch = '!1234567890abcdef1234567890abcdef';
const link = `agencyos://companion/v1#${now}!map!${site}!/workspace/tables/t1`;
const field = link.replace('/workspace/tables/t1', '/field/');

test.beforeEach(t => {
  t.mock.method(Date, 'now', () => now * 1000 + 999);
});

test('accepts all six screens and three table routes, with an optional TA branch only on field', () => {
  for (const mode of ['map', 'sheet', 'dice', 'clues', 'combat', 'keeper']) {
    for (const path of ['/workspace/tables/t1', '/coc/rooms/A_b-1', '/field/a', `/field/a${branch}`]) {
      const raw = link.replace('!map!', `!${mode}!`).replace('/workspace/tables/t1', path);
      assert.equal(pairOrigin(raw, false), site, raw);
    }
  }
  for (const raw of [link + branch, link.replace('workspace/tables', 'coc/rooms') + branch,
    field + 'x!', field + 'x!hq', field + 'x' + branch.toUpperCase(), field + 'x' + branch.slice(0, -1),
    field + 'x' + branch + '0', field + 'x' + branch + '!']) {
    assert.equal(pairOrigin(raw, false), '', raw);
  }
});

test('checks exact ten-digit seconds, inclusive 30s clock skew and exclusive five-minute lifetime', () => {
  for (const age of [-31, -30, 0, 299, 300]) {
    const raw = link.replace(String(now), String(now - age));
    assert.equal(pairOrigin(raw, false), age === -31 || age === 300 ? '' : site, raw);
  }
  for (const issued of ['', '179873740', `0${now}`, '1798737401.0', '179873740a']) {
    assert.equal(pairOrigin(link.replace(String(now), issued), false), '', issued);
  }
});

test('requires a canonical HTTPS origin, except for the exact USB address in debug builds', () => {
  for (const debug of [false, true]) {
    for (const origin of [site, 'https://example.org', 'https://192.168.1.1:65535']) {
      assert.equal(pairOrigin(link.replace(site, origin), debug), origin);
    }
    assert.equal(pairOrigin(link.replace(site, usb), debug), debug ? usb : '');
    for (const origin of ['https://EXAMPLE.org', 'https://example.org:443', 'https://example.org:0443',
      'https://example.org:65536', 'https://a..org', 'https://127.1', 'https://user:pass@example.org',
      `${site}/`, `${site}?x`, `${site}#x`, 'http://example.org', 'http://localhost:5378',
      'http://127.0.0.1:5379', 'http://127.0.0.1:05378', `${usb}/`]) {
      assert.equal(pairOrigin(link.replace(site, origin), debug), '', origin);
    }
  }
});

test('enforces 64-character IDs and the 150-byte QR limit independently', () => {
  const id = 'x'.repeat(64);
  assert.equal(pairOrigin(field + id, false), site);
  assert.equal(pairOrigin(field + id + 'x', false), '');
  const exact = field + id.slice(0, 150 - field.length - branch.length) + branch;
  assert.equal(exact.length, 150);
  assert.equal(pairOrigin(exact, false), site);
  assert.equal(pairOrigin(exact.replace('/field/', '/field/x'), false), '');
});

test('rejects malformed envelopes, non-table routes, extra data and untrimmed input', () => {
  for (const raw of ['', site, ' ' + link, link.replace('agencyos:', 'https:'),
    link.replace('companion', 'companion.example'), link.replace('/v1#', '/v1?redirect=#'),
    link.replace('/v1#', '/v2#'), link.replace('!map!', '!login!'), link.replace('/workspace/tables/', '/api/'),
    field, field + '..', link + '/', link + '/extra', link + '?token=123', link + '#hash', link + '%20',
    link + '\n', link + '\u0000', link + '中', link + "'", link + '!']) {
    assert.equal(pairOrigin(raw, false), '', raw);
  }
});
