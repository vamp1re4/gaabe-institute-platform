import { describe, expect, it } from 'vitest';
import { validateSignature } from './signatures';

describe('validateSignature', () => {
  it('accepts a genuine PDF header', () => {
    expect(validateSignature('application/pdf', new TextEncoder().encode('%PDF-1.7'))).toEqual({ accepted: true, detectedType: 'pdf' });
  });

  it('quarantines a mismatched image signature', () => {
    expect(validateSignature('image/png', new Uint8Array([1, 2, 3]))).toMatchObject({ accepted: false, code: 'signature_mismatch' });
  });

  it('holds SVG for an isolated sanitizer', () => {
    expect(validateSignature('image/svg+xml', new Uint8Array())).toMatchObject({ accepted: false, code: 'svg_requires_sanitization' });
  });

  it('recognizes ZIP-based Office documents', () => {
    expect(validateSignature('application/vnd.openxmlformats-officedocument.wordprocessingml.document', new Uint8Array([0x50, 0x4b, 0x03, 0x04]))).toEqual({ accepted: true, detectedType: 'zip-office' });
  });
});
