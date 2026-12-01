export type AiJobType = 'document_analysis' | 'worksheet_extraction' | 'translation' | 'semantic_marking' | 'report_generation';

const types: AiJobType[] = ['document_analysis', 'worksheet_extraction', 'translation', 'semantic_marking', 'report_generation'];

export function isAiJobType(value: unknown): value is AiJobType {
  return typeof value === 'string' && types.includes(value as AiJobType);
}

export function schemaFor(type: AiJobType): Record<string, unknown> {
  if (type === 'semantic_marking') return {
    type: 'object', additionalProperties: false,
    required: ['awarded_marks', 'feedback', 'matched_criteria', 'missing_criteria', 'confidence', 'review_required'],
    properties: {
      awarded_marks: { type: 'number', minimum: 0 }, feedback: { type: 'string', maxLength: 2000 },
      matched_criteria: { type: 'array', items: { type: 'string', maxLength: 500 }, maxItems: 30 },
      missing_criteria: { type: 'array', items: { type: 'string', maxLength: 500 }, maxItems: 30 },
      confidence: { type: 'number', minimum: 0, maximum: 1 }, review_required: { type: 'boolean' }, review_reason: { type: 'string', maxLength: 500 },
    },
  };
  if (type === 'translation') return {
    type: 'object', additionalProperties: false, required: ['translated_text', 'source_language', 'target_language'],
    properties: { translated_text: { type: 'string', maxLength: 20000 }, source_language: { type: 'string', maxLength: 20 }, target_language: { type: 'string', maxLength: 20 }, review_required: { type: 'boolean' } },
  };
  return {
    type: 'object', additionalProperties: false, required: ['summary', 'review_required'],
    properties: { summary: { type: 'string', maxLength: 10000 }, review_required: { type: 'boolean' }, review_reason: { type: 'string', maxLength: 500 } },
  };
}

export function validateOutput(type: AiJobType, output: unknown): output is Record<string, unknown> {
  if (!output || typeof output !== 'object' || Array.isArray(output)) return false;
  const result = output as Record<string, unknown>;
  if (typeof result.review_required !== 'boolean') return false;
  if (type === 'semantic_marking') return typeof result.awarded_marks === 'number' && Number.isFinite(result.awarded_marks) && result.awarded_marks >= 0 && typeof result.feedback === 'string' && Array.isArray(result.matched_criteria) && Array.isArray(result.missing_criteria) && typeof result.confidence === 'number' && Number.isFinite(result.confidence) && result.confidence >= 0 && result.confidence <= 1;
  if (type === 'translation') return typeof result.translated_text === 'string' && typeof result.source_language === 'string' && typeof result.target_language === 'string';
  return typeof result.summary === 'string';
}
