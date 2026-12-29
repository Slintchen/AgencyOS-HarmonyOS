import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';

function suffixesFor(type: string): string[] {
  switch (type) {
    case 'image/*':
      return ['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.svg', '.avif', '.heic', '.heif', '.tif', '.tiff', '.ico'];
    case 'image/jpeg':
      return ['.jpg', '.jpeg'];
    case 'image/png':
      return ['.png'];
    case 'image/webp':
      return ['.webp'];
    case 'image/gif':
      return ['.gif'];
    case 'application/pdf':
      return ['.pdf'];
    case 'application/json':
    case 'text/json':
      return ['.json'];
    case 'application/zip':
    case 'application/x-zip-compressed':
      return ['.zip'];
    default:
      return /^\.[a-z0-9_-]+$/.test(type) ? [type] : [];
  }
}

function suffixFilter(accept: string[]): string {
  const suffixes: string[] = [];
  for (const item of accept) {
    for (const token of item.split(',')) {
      const extensions = suffixesFor(token.trim().toLowerCase());
      // An unknown MIME or wildcard must not hide valid files from the Web form.
      if (extensions.length === 0) {
        return '';
      }
      for (const extension of extensions) {
        if (!suffixes.includes(extension)) {
          suffixes.push(extension);
        }
      }
    }
  }
  const filter = suffixes.join(',');
  return filter.length <= 100 ? filter : '';
}

async function selectDocuments(context: common.UIAbilityContext, param: FileSelectorParam,
  result: FileSelectorResult, multiple: boolean): Promise<void> {
  let uris: string[] = [];
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = multiple ? 500 : 1;
    const filter = suffixFilter(param.getAcceptType());
    if (filter.length > 0) {
      options.fileSuffixFilters = [filter];
    }
    uris = await new picker.DocumentViewPicker(context).select(options);
  } catch {
    // Picker cancellation and launch failure both finish the pending Web request.
    uris = [];
  }
  try {
    result.handleFileList(uris);
  } catch {
    // The Web component may have been destroyed while the system picker was open.
  }
}

export function chooseFiles(context: common.UIAbilityContext, param: FileSelectorParam,
  result: FileSelectorResult): boolean {
  const mode = param.getMode();
  if (mode !== FileSelectorMode.FileOpenMode && mode !== FileSelectorMode.FileOpenMultipleMode) {
    return false;
  }
  selectDocuments(context, param, result, mode === FileSelectorMode.FileOpenMultipleMode);
  return true;
}
