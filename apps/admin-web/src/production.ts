import { createProductionClients, publicBackendConfig } from '@gaabe/api';
import { onAuthStateChanged, signInWithEmailAndPassword, signOut, type User } from 'firebase/auth';
import { useEffect, useState } from 'react';

const configured = Boolean(import.meta.env.VITE_FIREBASE_API_KEY && import.meta.env.VITE_FIREBASE_APP_ID && import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY);
const clients = configured ? createProductionClients(publicBackendConfig(import.meta.env)) : null;
const assetWorkerUrl = import.meta.env.VITE_ASSET_WORKER_URL?.replace(/\/$/, '') ?? '';
const aiWorkerUrl = import.meta.env.VITE_AI_WORKER_URL?.replace(/\/$/, '') ?? 'https://gaabe-ai-gateway.shahulaan8.workers.dev';
export const productionAdminEnabled = configured;

export function useAdminUser() {
  const [user, setUser] = useState<User | null>(clients?.auth.currentUser ?? null);
  useEffect(() => clients ? onAuthStateChanged(clients.auth, setUser) : undefined, []);
  return user;
}

export async function signInAdmin(email: string, password: string) {
  if (!clients) throw new Error('Production administration is not configured.');
  await signInWithEmailAndPassword(clients.auth, email, password);
}

export async function signOutAdmin() { if (clients) await signOut(clients.auth); }

export async function loadStaffOrganization() {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  const { data, error } = await clients.supabase.from('organization_members').select('organization_id, role').limit(1).maybeSingle();
  if (error || !data || !['owner', 'admin', 'teacher'].includes(data.role)) throw new Error('This account does not have publishing access.');
  return data.organization_id;
}

export async function loadStaffContext() {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  const { data, error } = await clients.supabase.from('organization_members').select('organization_id, role').limit(1).maybeSingle();
  if (error || !data || !['owner', 'admin', 'teacher'].includes(data.role)) throw new Error('This account does not have publishing access.');
  return data as { organization_id: string; role: 'owner' | 'admin' | 'teacher' };
}

export async function loadCourses() {
  if (!clients) return [];
  const organizationId = await loadStaffOrganization();
  const { data, error } = await clients.supabase.from('courses').select('id, title, summary, status, access_tier, created_at').eq('organization_id', organizationId).order('created_at', { ascending: false });
  if (error) throw error;
  return data;
}

export async function createDraftCourse(input: { title: string; summary: string; accessTier: 'free' | 'premium' }) {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  const organizationId = await loadStaffOrganization();
  const slug = `${input.title.toLowerCase().trim().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '')}-${crypto.randomUUID().slice(0, 8)}`;
  const { error } = await clients.supabase.from('courses').insert({
    organization_id: organizationId,
    created_by_uid: clients.auth.currentUser.uid,
    slug,
    title: input.title.trim(),
    summary: input.summary.trim(),
    access_tier: input.accessTier,
  });
  if (error) throw error;
}

export async function savePublicProfile(input: { teacherName: string; teacherBio: string; contactEmail: string }) {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  const organizationId = await loadStaffOrganization();
  const { error } = await clients.supabase.from('organization_public_profiles').upsert({
    organization_id: organizationId,
    teacher_name: input.teacherName.trim(),
    teacher_bio: input.teacherBio.trim(),
    contact_email: input.contactEmail.trim().toLowerCase() || null,
    updated_by_uid: clients.auth.currentUser.uid,
  });
  if (error) throw error;
}

export async function addLearningPack(input: { courseId: string; moduleTitle: string; lessonTitle: string; lessonBody: string; worksheetTitle: string; question: string; presentationTitle: string; slides: string }) {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  const { data: existingModules, error: modulesError } = await clients.supabase.from('course_modules').select('position').eq('course_id', input.courseId).order('position', { ascending: false }).limit(1);
  if (modulesError) throw modulesError;
  const modulePosition = (existingModules?.[0]?.position ?? 0) + 1;
  const { data: module, error: moduleError } = await clients.supabase.from('course_modules').insert({ course_id: input.courseId, position: modulePosition, title: input.moduleTitle.trim() }).select('id').single();
  if (moduleError || !module) throw moduleError ?? new Error('Module could not be created.');
  const { data: lesson, error: lessonError } = await clients.supabase.from('lessons').insert({ module_id: module.id, position: 1, title: input.lessonTitle.trim(), body: { content: input.lessonBody.trim() }, duration_minutes: 15 }).select('id').single();
  if (lessonError || !lesson) throw lessonError ?? new Error('Lesson could not be created.');
  const { data: worksheet, error: worksheetError } = await clients.supabase.from('worksheets').insert({ lesson_id: lesson.id, title: input.worksheetTitle.trim(), published: true }).select('id').single();
  if (worksheetError || !worksheet) throw worksheetError ?? new Error('Worksheet could not be created.');
  const { error: questionError } = await clients.supabase.from('worksheet_questions').insert({ worksheet_id: worksheet.id, position: 1, prompt: { content: input.question.trim() }, question_type: 'short_answer', configuration: {} });
  if (questionError) throw questionError;
  const slides = input.slides.split('\n').map((line) => line.trim()).filter(Boolean).map((content, index) => ({ position: index + 1, content }));
  const { error: presentationError } = await clients.supabase.from('presentations').insert({ course_id: input.courseId, title: input.presentationTitle.trim(), slides, published: true, created_by_uid: clients.auth.currentUser.uid });
  if (presentationError) throw presentationError;
}

export async function submitCourseForReview(courseId: string) {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  const { error } = await clients.supabase.from('course_review_requests').upsert({ course_id: courseId, submitted_by_uid: clients.auth.currentUser.uid, status: 'pending', review_note: '' }, { onConflict: 'course_id' });
  if (error) throw error;
}

export async function approveCourse(courseId: string, reviewNote = '') {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('approve_course_review', { p_course_id: courseId, p_review_note: reviewNote });
  if (error) throw error;
}

export async function uploadCourseMaterial(courseId: string, file: File) {
  if (!clients?.auth.currentUser) throw new Error('Sign in first.');
  if (!assetWorkerUrl) throw new Error('Private upload service is not configured for this environment.');
  if (!file.name || !file.type || file.size < 1) throw new Error('Choose a supported, non-empty file.');
  const organizationId = await loadStaffOrganization();
  const token = await clients.auth.currentUser.getIdToken();
  const response = await fetch(`${assetWorkerUrl}/v1/assets`, {
    method: 'POST',
    headers: {
      authorization: `Bearer ${token}`,
      'content-type': file.type,
      'x-filename': encodeURIComponent(file.name),
      'x-organization-id': organizationId,
      'x-course-id': courseId,
    },
    body: file,
  });
  if (!response.ok) {
    const payload = await response.json().catch(() => null) as { error?: string } | null;
    throw new Error(payload?.error === 'content_type_mismatch' ? 'The selected file type does not match its extension.' : 'The material could not be uploaded.');
  }
  return response.json() as Promise<{ asset: { id: string; original_filename: string; processingStatus: string } }>;
}

export async function loadMarkingResults() {
  if (!clients) return [];
  const { data, error } = await clients.supabase.from('marking_results').select('id, status, maximum_marks, awarded_marks, student_feedback, created_at, marking_scheme_version_id').order('created_at', { ascending: false }).limit(100);
  if (error) throw error;
  return data ?? [];
}

export async function overrideMark(resultId: string, marks: number, reason: string) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('apply_teacher_mark_override', { p_marking_result_id: resultId, p_awarded_marks: marks, p_reason: reason });
  if (error) throw error;
}

export async function publishMark(resultId: string) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('publish_marking_result', { p_marking_result_id: resultId });
  if (error) throw error;
}

export async function enqueueSemanticMarking(input: { attemptId: string; questionId: string; markingSchemeId: string }) {
  if (!clients?.auth.currentUser || !aiWorkerUrl) throw new Error('AI marking is not configured for this environment.');
  const response = await fetch(`${aiWorkerUrl}/v1/ai/semantic-marking`, { method: 'POST', headers: { authorization: `Bearer ${await clients.auth.currentUser.getIdToken()}`, 'content-type': 'application/json' }, body: JSON.stringify(input) });
  if (!response.ok) throw new Error('The marking job could not be queued.');
  return response.json() as Promise<{ jobId: string; status: 'queued' }>;
}

export async function enqueueMarkingBatch(input: { markingSchemeId: string; attemptIds: string[] }) {
  if (!clients?.auth.currentUser || !aiWorkerUrl) throw new Error('AI marking is not configured for this environment.');
  if (input.attemptIds.length === 0 || input.attemptIds.length > 100) throw new Error('Select between 1 and 100 submitted worksheets.');
  const response = await fetch(`${aiWorkerUrl}/v1/ai/semantic-marking/batches`, {
    method: 'POST', headers: { authorization: `Bearer ${await clients.auth.currentUser.getIdToken()}`, 'content-type': 'application/json' },
    body: JSON.stringify(input),
  });
  if (!response.ok) throw new Error('The marking batch could not be queued.');
  return response.json() as Promise<{ batchId: string; queuedJobs: number; totalAnswers: number }>;
}

export async function loadMarkingSchemes() {
  if (!clients) return [];
  const { data, error } = await clients.supabase.from('marking_scheme_versions').select('id, worksheet_version_id, version_number, status, strictness, marking_language, marking_options, teacher_instructions, created_at').order('created_at', { ascending: false });
  if (error) throw error;
  return data ?? [];
}

export async function loadWorksheetVersionsForMarking() {
  if (!clients) return [];
  const { data, error } = await clients.supabase.from('worksheet_versions').select('id, title, version_number, status').in('status', ['published', 'draft']).order('created_at', { ascending: false }).limit(100);
  if (error) throw error;
  return data ?? [];
}

export async function loadWorksheetVersionQuestions(versionId: string) {
  if (!clients || !versionId) return [];
  const { data, error } = await clients.supabase.from('worksheet_version_questions').select('id, position, prompt, maximum_marks').eq('worksheet_version_id', versionId).order('position');
  if (error) throw error;
  return data ?? [];
}

export async function createMarkingSchemeDraft(input: { worksheetVersionId: string; language: string; instructions: string }) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { data, error } = await clients.supabase.rpc('create_marking_scheme_draft', { p_worksheet_version_id: input.worksheetVersionId, p_marking_language: input.language, p_teacher_instructions: input.instructions });
  if (error || !data) throw error ?? new Error('Could not create marking scheme.');
  return data as { id: string };
}

export async function replaceMarkingCriteria(markingSchemeId: string, criteria: Array<{ question_id: string; position: number; maximum_marks: number; criterion: string; accepted_alternatives: string[] }>) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('replace_marking_criteria', { p_marking_scheme_version_id: markingSchemeId, p_criteria: criteria });
  if (error) throw error;
}

export async function approveMarkingScheme(markingSchemeId: string) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('approve_marking_scheme', { p_marking_scheme_version_id: markingSchemeId });
  if (error) throw error;
}

export async function loadMarkingBatches() {
  if (!clients) return [];
  const { data, error } = await clients.supabase.from('ai_marking_batches').select('id, marking_scheme_version_id, status, total_answers, completed_answers, failed_answers, created_at, completed_at').order('created_at', { ascending: false }).limit(25);
  if (error) throw error;
  return data ?? [];
}

export async function loadSubmittedAttempts(markingSchemeId: string) {
  if (!clients || !markingSchemeId) return [];
  const { data: scheme, error: schemeError } = await clients.supabase.from('marking_scheme_versions').select('worksheet_version_id').eq('id', markingSchemeId).maybeSingle();
  if (schemeError || !scheme) throw schemeError ?? new Error('Marking scheme not found.');
  const { data, error } = await clients.supabase.from('worksheet_attempts').select('id, learner_uid, submitted_at').eq('worksheet_version_id', scheme.worksheet_version_id).not('submitted_at', 'is', null).order('submitted_at', { ascending: false }).limit(100);
  if (error) throw error;
  return data ?? [];
}

export async function saveMarkingSettings(input: { markingSchemeId: string; strictness: string; markingLanguage: string; teacherInstructions: string }) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('update_marking_scheme_settings', {
    p_marking_scheme_version_id: input.markingSchemeId, p_strictness: input.strictness,
    p_marking_language: input.markingLanguage, p_marking_options: {}, p_teacher_instructions: input.teacherInstructions,
  });
  if (error) throw error;
}

export async function saveCalibrationSample(input: { markingSchemeId: string; attemptId: string; teacherScore: number; notes: string }) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('add_ai_marking_calibration_sample', {
    p_marking_scheme_version_id: input.markingSchemeId, p_attempt_id: input.attemptId,
    p_teacher_score: input.teacherScore, p_notes: input.notes || null,
  });
  if (error) throw error;
}

export async function loadCalibrationMetrics(markingSchemeId: string) {
  if (!clients || !markingSchemeId) return null;
  const { data, error } = await clients.supabase.rpc('get_ai_marking_calibration_metrics', { p_marking_scheme_version_id: markingSchemeId });
  if (error) throw error;
  return (data?.[0] ?? null) as { sample_count: number; compared_count: number; mean_absolute_error: number; over_mark_count: number; under_mark_count: number } | null;
}

export async function loadStaffLearners() {
  if (!clients) return [];
  const { data, error } = await clients.supabase.rpc('list_staff_learners');
  if (error) throw error;
  return (data ?? []) as Array<{ firebase_uid: string; display_name: string; email: string | null }>;
}
export async function linkGuardian(input: { guardianEmail: string; learnerUid: string; evidence: string }) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { error } = await clients.supabase.rpc('link_guardian_to_learner', { p_guardian_email: input.guardianEmail, p_learner_uid: input.learnerUid, p_evidence_reference: input.evidence });
  if (error) throw error;
}
export async function createAndPublishRecommendation(input: { learnerUid: string; title: string; body: string; locale: string }) {
  if (!clients) throw new Error('Production administration is not configured.');
  const { data, error } = await clients.supabase.rpc('create_learning_recommendation', { p_learner_uid: input.learnerUid, p_title: input.title, p_body: input.body, p_locale: input.locale });
  if (error || !data) throw error ?? new Error('Recommendation could not be created.');
  const { error: publishError } = await clients.supabase.rpc('publish_learning_recommendation', { p_id: (data as { id: string }).id });
  if (publishError) throw publishError;
}
