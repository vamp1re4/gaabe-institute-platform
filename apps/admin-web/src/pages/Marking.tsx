import { useEffect, useState } from 'react';
import { Button, Notice } from '@gaabe/ui';
import { C } from '@gaabe/i18n';
import { loadMarkingResults, overrideMark, publishMark, useAdminUser } from '../production';

type Result = Awaited<ReturnType<typeof loadMarkingResults>>[number];
export function Marking() {
  const user = useAdminUser(); const [items, setItems] = useState<Result[]>([]); const [message, setMessage] = useState(''); const [busy, setBusy] = useState('');
  const refresh = async () => { try { setItems(await loadMarkingResults()); } catch { setMessage('Marking results could not be loaded.'); } };
  useEffect(() => { if (user) void refresh(); }, [user]);
  async function publish(id: string) { setBusy(id); try { await publishMark(id); await refresh(); } catch (e) { setMessage(e instanceof Error ? e.message : 'Could not publish result.'); } finally { setBusy(''); } }
  async function override(id: string, maximum: number) { const raw = window.prompt(`Award marks (0–${maximum})`); const reason = window.prompt('Reason for this teacher override'); if (raw === null || reason === null) return; const marks = Number(raw); setBusy(id); try { await overrideMark(id, marks, reason); await refresh(); } catch (e) { setMessage(e instanceof Error ? e.message : 'Could not save override.'); } finally { setBusy(''); } }
  if (!user) return <Notice><C>Sign in as staff to review marking.</C></Notice>;
  return <section className="stack"><p className="muted"><C>AI results are never published automatically. Review each result, override it if needed, then publish it for the learner.</C></p>{message && <Notice tone="error">{message}</Notice>}{items.length === 0 ? <Notice><C>No marking results are waiting for review.</C></Notice> : <div className="grid">{items.map((item) => <article className="card glass-liquid stack" key={item.id}><strong><C>Marking result</C></strong><p><C>Status:</C> {item.status}</p><p><C>Score:</C> {item.awarded_marks ?? '—'} / {item.maximum_marks}</p>{item.student_feedback && <p>{item.student_feedback}</p>}<div className="row"><Button size="sm" variant="ghost" disabled={busy === item.id} onClick={() => void override(item.id, Number(item.maximum_marks))}><C>Override</C></Button>{item.status !== 'published' && <Button size="sm" disabled={busy === item.id || !['marked','teacher_overridden'].includes(item.status)} onClick={() => void publish(item.id)}><C>Publish result</C></Button>}</div></article>)}</div>}</section>;
}
