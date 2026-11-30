import { describe, expect, it } from 'vitest';
import { gradeDeterministic } from './secure-grade';

describe('server-authoritative deterministic grading rules', () => {
  it('normalizes equivalent short text but never exceeds maximum marks', () => {
    expect(gradeDeterministic('  HONESTY! ', { maximumMarks: 3, expected: 'honesty' })).toEqual({ awardedMarks: 3, matched: true, reviewRequired: false });
  });
  it('does not accept a keyword-only non-answer', () => {
    expect(gradeDeterministic('honesty maybe', { maximumMarks: 3, expected: 'honesty' }).awardedMarks).toBe(0);
  });
  it('keeps object keys stable for matching questions', () => {
    expect(gradeDeterministic({ b: '2', a: '1' }, { maximumMarks: 2, expected: { a: '1', b: '2' } }).matched).toBe(true);
  });
});
