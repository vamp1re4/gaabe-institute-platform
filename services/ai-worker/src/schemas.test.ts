import { describe, expect, it } from 'vitest';
import { isAiJobType, validateOutput } from './schemas';

describe('AI gateway schema guards', () => {
  it('allows only registered job types', () => {
    expect(isAiJobType('semantic_marking')).toBe(true);
    expect(isAiJobType('run_sql')).toBe(false);
  });
  it('rejects marking output that omits review state', () => {
    expect(validateOutput('semantic_marking', { awarded_marks: 1, feedback: 'Good answer' })).toBe(false);
  });
  it('accepts bounded structured translation output', () => {
    expect(validateOutput('translation', { translated_text: 'މަރުޙަބާ', source_language: 'en', target_language: 'dv', review_required: true })).toBe(true);
  });
});
