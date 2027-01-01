import { mountOnboardingDoors, type OnboardingDoorDeps } from '../../onboarding/doors.js';
import type { DoorGroup } from './group.js';

/** The onboarding doors when nothing was passed in: fail closed and loudly. */
const onboardingNotConfigured: OnboardingDoorDeps = {
  onboarding: {
    saveAnswer: () => Promise.reject(new Error('onboarding is not configured')),
    latestAnswers: () => Promise.reject(new Error('onboarding is not configured')),
    chatAnswers: () => Promise.reject(new Error('onboarding is not configured')),
    saveProfile: () => Promise.reject(new Error('onboarding is not configured')),
    retireProfiles: () => Promise.reject(new Error('onboarding is not configured')),
    complete: () => Promise.reject(new Error('onboarding is not configured')),
  },
  startIngest: () => undefined,
};

/** First run: the answers and the step into the journal (BE2.2b.min). */
export const onboarding: DoorGroup = {
  name: 'onboarding',
  routes: ['/v2/onboarding/answers', '/v2/onboarding/complete', '/v2/onboarding/dreaming', '/v2/onboarding/next-turn', '/v2/onboarding/reflect'],
  mount: (router, door, deps) => mountOnboardingDoors(router, door, deps.onboarding ?? onboardingNotConfigured),
};
