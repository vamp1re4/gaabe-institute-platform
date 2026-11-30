export type ValidationResult = { accepted: true; detectedType: string } | { accepted: false; code: 'signature_mismatch' | 'svg_requires_sanitization'; detail: string };

function starts(bytes: Uint8Array, signature: number[]) {
  return signature.every((value, index) => bytes[index] === value);
}

function ascii(bytes: Uint8Array, start = 0, length = bytes.length) {
  return new TextDecoder().decode(bytes.slice(start, start + length));
}

export function validateSignature(contentType: string, bytes: Uint8Array): ValidationResult {
  if (contentType === 'image/svg+xml') return { accepted: false, code: 'svg_requires_sanitization', detail: 'SVG must be sanitized by the isolated renderer before use.' };
  if (contentType === 'application/pdf') return starts(bytes, [0x25, 0x50, 0x44, 0x46, 0x2d]) ? { accepted: true, detectedType: 'pdf' } : { accepted: false, code: 'signature_mismatch', detail: 'PDF signature is missing.' };
  if (contentType === 'image/png') return starts(bytes, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) ? { accepted: true, detectedType: 'png' } : { accepted: false, code: 'signature_mismatch', detail: 'PNG signature is missing.' };
  if (contentType === 'image/jpeg') return starts(bytes, [0xff, 0xd8, 0xff]) ? { accepted: true, detectedType: 'jpeg' } : { accepted: false, code: 'signature_mismatch', detail: 'JPEG signature is missing.' };
  if (contentType === 'image/gif') return ascii(bytes, 0, 6).match(/^GIF8[79]a$/) ? { accepted: true, detectedType: 'gif' } : { accepted: false, code: 'signature_mismatch', detail: 'GIF signature is missing.' };
  if (contentType === 'image/webp') return ascii(bytes, 0, 4) === 'RIFF' && ascii(bytes, 8, 4) === 'WEBP' ? { accepted: true, detectedType: 'webp' } : { accepted: false, code: 'signature_mismatch', detail: 'WebP signature is missing.' };
  if (contentType === 'audio/wav') return ascii(bytes, 0, 4) === 'RIFF' && ascii(bytes, 8, 4) === 'WAVE' ? { accepted: true, detectedType: 'wav' } : { accepted: false, code: 'signature_mismatch', detail: 'WAV signature is missing.' };
  if (contentType === 'audio/ogg') return ascii(bytes, 0, 4) === 'OggS' ? { accepted: true, detectedType: 'ogg' } : { accepted: false, code: 'signature_mismatch', detail: 'Ogg signature is missing.' };
  if (contentType === 'video/mp4' || contentType === 'audio/mp4') return ascii(bytes, 4, 4) === 'ftyp' ? { accepted: true, detectedType: 'iso-base-media' } : { accepted: false, code: 'signature_mismatch', detail: 'ISO media signature is missing.' };
  if (contentType === 'video/webm') return starts(bytes, [0x1a, 0x45, 0xdf, 0xa3]) ? { accepted: true, detectedType: 'webm' } : { accepted: false, code: 'signature_mismatch', detail: 'WebM signature is missing.' };
  if (contentType.startsWith('application/vnd.openxmlformats-officedocument') || contentType.startsWith('application/vnd.oasis.opendocument')) return starts(bytes, [0x50, 0x4b, 0x03, 0x04]) ? { accepted: true, detectedType: 'zip-office' } : { accepted: false, code: 'signature_mismatch', detail: 'Office document archive signature is missing.' };
  if (contentType === 'application/msword' || contentType === 'application/vnd.ms-powerpoint' || contentType === 'application/vnd.ms-excel') return starts(bytes, [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]) ? { accepted: true, detectedType: 'ole-office' } : { accepted: false, code: 'signature_mismatch', detail: 'Legacy Office signature is missing.' };
  if (contentType === 'application/rtf') return ascii(bytes, 0, 5) === '{\\rtf' ? { accepted: true, detectedType: 'rtf' } : { accepted: false, code: 'signature_mismatch', detail: 'RTF signature is missing.' };
  // Plain-text formats have no reliable binary magic number. They remain
  // private and require the next isolated processor stage before publication.
  return { accepted: true, detectedType: 'text-unverified' };
}
