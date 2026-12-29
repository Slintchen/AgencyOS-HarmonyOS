// Shared by server selection and ArkWeb navigation. Parse the original text before
// any URL implementation can strip whitespace, rewrite a host or resolve a path.
const DEBUG_ORIGIN: string = 'http://127.0.0.1:5378';
const URL_SUFFIX: RegExp = new RegExp('[/?#]');
const UNSAFE: RegExp = new RegExp('[\\\\\\s\\p{Cc}\\p{Cf}<>"`{}|^]|%(?![0-9a-f]{2})|%(?:[01][0-9a-f]|5c|7f)', 'iu');
const LABEL: RegExp = new RegExp('^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$');
const NUMERIC_END: RegExp = new RegExp('^(?:[0-9]+|0x[0-9a-f]*)$', 'i');
const OCTET: RegExp = new RegExp('^(?:0|[1-9][0-9]{0,2})$');
const PORT: RegExp = new RegExp('^[1-9][0-9]{0,4}$');

function validHost(host: string): boolean {
  if (host.length === 0 || host.length > 253) {
    return false;
  }
  const labels = host.split('.');
  // A numeric final label triggers IPv4 interpretation in web engines. Require
  // four decimal octets, never abbreviated, octal or hexadecimal forms.
  if (NUMERIC_END.test(labels[labels.length - 1])) {
    if (labels.length !== 4) {
      return false;
    }
    for (const octet of labels) {
      if (!OCTET.test(octet) || Number(octet) > 255) {
        return false;
      }
    }
    return true;
  }
  for (const label of labels) {
    // No IDNA conversion or unchecked A-labels in the ASCII-only policy.
    if (!LABEL.test(label) || label.toLowerCase().startsWith('xn--')) {
      return false;
    }
  }
  return true;
}

function parse(raw: string, originOnly: boolean, debug: boolean): string {
  if (!raw || UNSAFE.test(raw)) {
    return '';
  }
  const separator = raw.indexOf('://');
  const scheme = raw.substring(0, separator);
  if (scheme.toLowerCase() !== 'https' && !(debug && scheme === 'http')) {
    return '';
  }
  const rest = raw.substring(separator + 3);
  const end = rest.search(URL_SUFFIX);
  if (originOnly && end >= 0 && rest.substring(end) !== '/') {
    return '';
  }
  const authority = end < 0 ? rest : rest.substring(0, end);
  if (scheme === 'http') {
    return 'http://' + authority === DEBUG_ORIGIN ? DEBUG_ORIGIN : '';
  }
  const colon = authority.indexOf(':');
  const host = colon < 0 ? authority : authority.substring(0, colon);
  const port = colon < 0 ? '443' : authority.substring(colon + 1);
  if (!validHost(host) || !PORT.test(port) || Number(port) > 65535) {
    return '';
  }
  return 'https://' + host.toLowerCase() + (port === '443' ? '' : ':' + port);
}

export function normalize(raw: string, debug: boolean): string {
  return parse(raw, true, debug);
}

// The caller supplies the canonical origin returned by normalize for this build.
export function sameOrigin(origin: string, url: string): boolean {
  return origin !== '' && origin === parse(url, false, origin === DEBUG_ORIGIN);
}

export function external(url: string): boolean {
  return parse(url, false, false) !== '';
}
