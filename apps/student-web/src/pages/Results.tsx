import { useEffect, useState } from 'react';
import { C } from '@gaabe/i18n';
import { Notice } from '@gaabe/ui';
import { createProductionClients, publicBackendConfig } from '@gaabe/api';
import { useProductionUser } from '../production-auth';

const enabled = Boolean(import.meta.env.VITE_FIREBASE_API_KEY && import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY);
const clients = enabled ? createProductionClients(publicBackendConfig(import.meta.env)) : null;
type Result = { id: string; awarded_marks: number; maximum_marks: number; student_feedback: string | null; published_at: string };
export function Results() {
  const user = useProductionUser(); const [items, setItems] = useState<Result[]>([]); const [error, setError] = useState('');
  useEffect(() => { if (!clients || !user) return; void clients.supabase.from('marking_results').select('id, awarded_marks, maximum_marks, student_feedback, published_at').eq('status','published').order('published_at',{ascending:false}).then(({data,error}) => error ? setError('Results are temporarily unavailable.') : setItems((data ?? []) as Result[])); }, [user?.uid]);
  if (!user) return <div className="container page"><Notice><C>Sign in to view teacher-published results.</C></Notice></div>;
  return <main className="container page stack"><h1><C>Results and feedback</C></h1>{error && <Notice tone="error">{error}</Notice>}{!error && items.length === 0 && <Notice><C>Your teacher has not published any results yet.</C></Notice>}{items.map((item) => <article className="card stack" key={item.id}><strong><C>Teacher-reviewed result</C></strong><p><C>Score:</C> {item.awarded_marks} / {item.maximum_marks}</p>{item.student_feedback && <p>{item.student_feedback}</p>}</article>)}</main>;
}
