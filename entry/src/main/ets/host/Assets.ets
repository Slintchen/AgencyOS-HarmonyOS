import { application } from '@kit.AbilityKit';
import { sameOrigin } from './Origin';

const ENTRIES: string[] = [
  '/index.html', '/character-artist.html', '/character-lab.html', '/plans/character-lab.html',
  '/studio-lab.html', '/tactical-map.html'
];
const ROOT_FILES: string[] = [
  '/favicon.svg', '/favicon.ico', '/manifest.webmanifest', '/module.json', '/agencyos-192.png', '/agencyos-512.png'
];
const DIRECTORIES: string[] = [
  '/assets', '/pdfjs', '/character-packs', '/downloads', '/fonts', '/licenses', '/module-cards'
];
const QUERY_OR_FRAGMENT: RegExp = new RegExp('[?#]');
const BAD_PATH: RegExp = new RegExp('[\\\\%?#\\x00-\\x1f\\x7f-\\x9f\\ufffd]|//|(?:^|/)\\.{1,2}(?:/|$)');
const ENCODED_SLASH: RegExp = new RegExp('%2f', 'i');
const contents: Map<string, Set<string>> = new Map<string, Set<string>>();

function under(path: string, root: string): boolean {
  return path === root || path.startsWith(root + '/');
}

function bundled(path: string): boolean {
  if (ROOT_FILES.includes(path) || path.endsWith('.html')) {
    return true;
  }
  for (const root of DIRECTORIES) {
    if (under(path, root)) {
      return true;
    }
  }
  return false;
}

function mimeType(path: string): string {
  switch (path.substring(path.lastIndexOf('.') + 1).toLowerCase()) {
    case 'html': return 'text/html';
    case 'js':
    case 'mjs': return 'text/javascript';
    case 'css': return 'text/css';
    case 'json':
    case 'map': return 'application/json';
    case 'webmanifest': return 'application/manifest+json';
    case 'svg': return 'image/svg+xml';
    case 'ico': return 'image/x-icon';
    case 'png': return 'image/png';
    case 'jpg':
    case 'jpeg': return 'image/jpeg';
    case 'webp': return 'image/webp';
    case 'gif': return 'image/gif';
    case 'avif': return 'image/avif';
    case 'woff': return 'font/woff';
    case 'woff2': return 'font/woff2';
    case 'ttf': return 'font/ttf';
    case 'otf': return 'font/otf';
    case 'pfb': return 'application/x-font-type1';
    case 'icc': return 'application/vnd.iccprofile';
    case 'wasm': return 'application/wasm';
    case 'zip': return 'application/zip';
    case 'pdf': return 'application/pdf';
    case 'md': return 'text/markdown';
    case 'txt': return 'text/plain';
    default: return path.includes('/LICENSE') ? 'text/plain' : 'application/octet-stream';
  }
}

function response(code: number, reason: string, mime: string, data: string | Resource): WebResourceResponse {
  const result = new WebResourceResponse();
  result.setResponseCode(code);
  result.setReasonMessage(reason);
  result.setResponseHeader([
    { headerKey: 'Cache-Control', headerValue: 'no-store' },
    { headerKey: 'X-Content-Type-Options', headerValue: 'nosniff' }
  ]);
  result.setResponseMimeType(mime);
  if (mime.startsWith('text/') || mime.endsWith('json') || mime === 'image/svg+xml') {
    result.setResponseEncoding('UTF-8');
  }
  result.setResponseData(data);
  return result;
}

function error(code: number, reason: string): WebResourceResponse {
  return response(code, reason, 'text/plain', reason);
}

function local(path: string): WebResourceResponse {
  // $rawfile constructs a reference, not an existence check. Cache directory
  // listings from this HAP so a stale chunk URL fails locally without reading its body twice.
  const file = 'web' + path;
  const slash = file.lastIndexOf('/');
  const directory = file.substring(0, slash);
  const name = file.substring(slash + 1);
  try {
    let names = contents.get(directory);
    if (names === undefined) {
      const manager = application.getApplicationContext().resourceManager;
      names = new Set<string>(manager.getRawFileListSync(directory));
      contents.set(directory, names);
    }
    if (!names.has(name) || (!name.includes('.') && application.getApplicationContext().resourceManager.isRawDir(file))) {
      return error(404, 'Not Found');
    }
    return response(200, 'OK', mimeType(path), $rawfile(file));
  } catch {
    return error(404, 'Not Found');
  }
}

// Only subresources can fall through to ArkWeb's network stack.
export function intercept(origin: string, request: WebResourceRequest): WebResourceResponse | null {
  const main = request.isMainFrame();
  const url = request.getRequestUrl();
  // Validate the authority separately so a query cannot make a local script look remote.
  const end = url.search(QUERY_OR_FRAGMENT);
  const clean = end < 0 ? url : url.substring(0, end);
  const start = clean.indexOf('/', clean.indexOf('://') + 3);
  const authority = start < 0 ? clean : clean.substring(0, start);
  if (!sameOrigin(origin, authority)) {
    return main ? error(403, 'Forbidden') : null;
  }
  const encoded = start < 0 ? '/' : clean.substring(start);
  if (under(encoded, '/api') || under(encoded, '/socket.io')) {
    return main ? error(403, 'Forbidden') : null;
  }
  let path: string;
  try {
    path = decodeURIComponent(encoded);
  } catch {
    return error(400, 'Bad Request');
  }
  if (BAD_PATH.test(path) || ENCODED_SLASH.test(encoded)) {
    return error(400, 'Bad Request');
  }
  // Native navigation handles server selection before a document can load.
  if (path === '/__android__/server') {
    return error(403, 'Forbidden');
  }
  if (under(path, '/api') || under(path, '/socket.io')) {
    return main ? error(403, 'Forbidden') : null;
  }
  const entry = ENTRIES.includes(path);
  const asset = bundled(path);
  if (!main && !asset) {
    return null;
  }
  if (request.getRequestMethod() !== 'GET') {
    return error(405, 'Method Not Allowed');
  }
  if (path.endsWith('.html') && !entry) {
    return error(404, 'Not Found');
  }
  if (main && asset && !entry) {
    return error(403, 'Forbidden');
  }
  return local(asset ? path : '/index.html');
}
