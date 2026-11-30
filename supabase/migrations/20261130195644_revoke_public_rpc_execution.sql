-- SECURITY DEFINER functions are REST-exposed from public. Explicitly remove
-- inherited anonymous execution; only browser-facing functions are granted to
-- authenticated, while processor functions are service-role-only.
revoke execute on function public.create_uploaded_asset(uuid, uuid, text, text, text, bigint, uuid) from anon;
revoke execute on function public.create_worksheet_draft(uuid, text, jsonb) from anon;
revoke execute on function public.replace_worksheet_draft_questions(uuid, timestamptz, jsonb) from anon;
revoke execute on function public.publish_worksheet_draft(uuid) from anon;
revoke execute on function public.begin_worksheet_attempt(uuid) from anon;
revoke execute on function public.save_worksheet_answer(uuid, uuid, jsonb, integer) from anon;
revoke execute on function public.submit_worksheet_attempt(uuid) from anon;
revoke execute on function public.apply_teacher_mark_override(uuid, numeric, text) from anon;
revoke execute on function public.enqueue_semantic_marking_job(uuid, uuid, uuid) from anon;
revoke execute on function public.publish_marking_result(uuid) from anon;

revoke execute on function public.claim_asset_processing_job(uuid) from anon, authenticated;
revoke execute on function public.complete_asset_validation(uuid, text, text, text, jsonb) from anon, authenticated;
revoke execute on function public.claim_ai_job(uuid) from anon, authenticated;
revoke execute on function public.complete_ai_job(uuid, text, jsonb, text, integer, integer, text, text) from anon, authenticated;
revoke execute on function public.record_semantic_marking_result(uuid) from anon, authenticated;

grant execute on function public.create_uploaded_asset(uuid, uuid, text, text, text, bigint, uuid) to authenticated;
grant execute on function public.create_worksheet_draft(uuid, text, jsonb) to authenticated;
grant execute on function public.replace_worksheet_draft_questions(uuid, timestamptz, jsonb) to authenticated;
grant execute on function public.publish_worksheet_draft(uuid) to authenticated;
grant execute on function public.begin_worksheet_attempt(uuid) to authenticated;
grant execute on function public.save_worksheet_answer(uuid, uuid, jsonb, integer) to authenticated;
grant execute on function public.submit_worksheet_attempt(uuid) to authenticated;
grant execute on function public.apply_teacher_mark_override(uuid, numeric, text) to authenticated;
grant execute on function public.enqueue_semantic_marking_job(uuid, uuid, uuid) to authenticated;
grant execute on function public.publish_marking_result(uuid) to authenticated;
grant execute on function public.claim_asset_processing_job(uuid) to service_role;
grant execute on function public.complete_asset_validation(uuid, text, text, text, jsonb) to service_role;
grant execute on function public.claim_ai_job(uuid) to service_role;
grant execute on function public.complete_ai_job(uuid, text, jsonb, text, integer, integer, text, text) to service_role;
grant execute on function public.record_semantic_marking_result(uuid) to service_role;
