export type UploadKind = 'document' | 'presentation' | 'spreadsheet' | 'image' | 'audio' | 'video';

type AllowedUpload = { contentType: string; kind: UploadKind };

const ALLOWED_BY_EXTENSION: Readonly<Record<string, AllowedUpload>> = {
  pdf: { contentType: 'application/pdf', kind: 'document' },
  doc: { contentType: 'application/msword', kind: 'document' },
  docx: { contentType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', kind: 'document' },
  odt: { contentType: 'application/vnd.oasis.opendocument.text', kind: 'document' },
  rtf: { contentType: 'application/rtf', kind: 'document' },
  txt: { contentType: 'text/plain', kind: 'document' },
  md: { contentType: 'text/markdown', kind: 'document' },
  ppt: { contentType: 'application/vnd.ms-powerpoint', kind: 'presentation' },
  pptx: { contentType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation', kind: 'presentation' },
  odp: { contentType: 'application/vnd.oasis.opendocument.presentation', kind: 'presentation' },
  xls: { contentType: 'application/vnd.ms-excel', kind: 'spreadsheet' },
  xlsx: { contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', kind: 'spreadsheet' },
  csv: { contentType: 'text/csv', kind: 'spreadsheet' },
  ods: { contentType: 'application/vnd.oasis.opendocument.spreadsheet', kind: 'spreadsheet' },
  png: { contentType: 'image/png', kind: 'image' },
  jpg: { contentType: 'image/jpeg', kind: 'image' },
  jpeg: { contentType: 'image/jpeg', kind: 'image' },
  webp: { contentType: 'image/webp', kind: 'image' },
  gif: { contentType: 'image/gif', kind: 'image' },
  svg: { contentType: 'image/svg+xml', kind: 'image' },
  mp3: { contentType: 'audio/mpeg', kind: 'audio' },
  wav: { contentType: 'audio/wav', kind: 'audio' },
  m4a: { contentType: 'audio/mp4', kind: 'audio' },
  ogg: { contentType: 'audio/ogg', kind: 'audio' },
  mp4: { contentType: 'video/mp4', kind: 'video' },
  webm: { contentType: 'video/webm', kind: 'video' },
  mov: { contentType: 'video/quicktime', kind: 'video' },
};

export type UploadValidation = { ok: true; extension: string; kind: UploadKind; contentType: string } | { ok: false; code: 'invalid_filename' | 'unsupported_file_type' | 'content_type_mismatch' };

export function validateUpload(filename: string | null, declaredContentType: string): UploadValidation {
  if (!filename || filename.length > 255 || /[\\/\u0000-\u001f]/.test(filename)) return { ok: false, code: 'invalid_filename' };
  const extension = filename.toLowerCase().split('.').at(-1);
  if (!extension || filename.startsWith('.') || !ALLOWED_BY_EXTENSION[extension]) return { ok: false, code: 'unsupported_file_type' };
  const allowed = ALLOWED_BY_EXTENSION[extension];
  if (declaredContentType !== allowed.contentType) return { ok: false, code: 'content_type_mismatch' };
  return { ok: true, extension, kind: allowed.kind, contentType: allowed.contentType };
}
