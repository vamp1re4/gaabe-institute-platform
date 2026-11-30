import { normalizeText } from './grade';

export type DeterministicCriterion = {
  maximumMarks: number;
  expected: unknown;
  acceptedAlternatives?: unknown[];
};

export type DeterministicMark = { awardedMarks: number; matched: boolean; reviewRequired: false };

function canonical(value: unknown): string {
  if (typeof value === 'string') return JSON.stringify(normalizeText(value));
  if (Array.isArray(value)) return `[${value.map(canonical).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.entries(value as Record<string, unknown>).sort(([a], [b]) => a.localeCompare(b)).map(([key, child]) => `${JSON.stringify(key)}:${canonical(child)}`).join(',')}}`;
  }
  return JSON.stringify(value);
}

/**
 * For question forms with an exact, teacher-approved answer. Open text and
 * essays intentionally do not pass through this helper; they wait for the
 * semantic-marking gateway and teacher moderation.
 */
export function gradeDeterministic(answer: unknown, criterion: DeterministicCriterion): DeterministicMark {
  if (!Number.isFinite(criterion.maximumMarks) || criterion.maximumMarks < 0) throw new Error('invalid_maximum_marks');
  const given = canonical(answer);
  const accepted = [criterion.expected, ...(criterion.acceptedAlternatives ?? [])].map(canonical);
  const matched = accepted.includes(given);
  return { awardedMarks: matched ? criterion.maximumMarks : 0, matched, reviewRequired: false };
}
