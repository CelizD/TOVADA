import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../lib/auth';
import { OnboardingForm } from './form';

export const dynamic = 'force-dynamic';

export default async function OnboardingPage() {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const { data, error } =
    await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (error || (data.nextLevel === 'aal2' && data.currentLevel !== 'aal2')) {
    redirect('/auth');
  }
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/auth">Volver a mi cuenta</Link>
      <h1>Alta de empresa</h1>
      <OnboardingForm requestId={crypto.randomUUID()} />
    </main>
  );
}
