import type { ImportDoorDeps } from '../../imports/doors.js';
import type { SourceDoorDeps } from '../../sources/doors.js';
import type { Router } from 'express';
import type { DoorFactory } from '../door.js';
import type { DiagnosticsStore } from '../../diagnostics/store.js';
import type { InviteDoorDeps } from '../../invites/doors.js';
import type { BriefDoorDeps } from '../../briefs/doors.js';
import type { GuessDoorDeps } from '../../guesses/doors.js';
import type { GoalDoorDeps } from '../../goals/doors.js';
import type { EntryDoorDeps } from '../../entries/doors.js';
import type { AccountDoorDeps } from '../../account/doors.js';
import type { PodcastDoorDeps } from '../../podcasts/doors.js';
import type { OnboardingDoorDeps } from '../../onboarding/doors.js';
import type { CorrectionDoorDeps } from '../../corrections/doors.js';
import type { YouDoorDeps } from '../../you/doors.js';
import type { ShareDoorDeps } from '../../shares/doors.js';
import type { DeviceDoorDeps } from '../../devices/doors.js';
import type { ConversationDoorDeps } from '../../conversation/doors.js';
import type { ThreadDoorDeps } from '../../threads/doors.js';
import type { NotificationDoorDeps } from '../../notifications/doors.js';
import type { UsageDoorDeps } from '../../usage/doors.js';
import type { FeedbackDoorDeps } from '../../feedback/doors.js';
import type { VoiceDoorDeps } from '../../voice/doors.js';

/**
 * What the `/v2` router needs from outside (P.split.server: moved here from
 * router.ts so each group file can name its own slice). app.ts builds it.
 */
export interface V2RouterDeps {
  shares?: ShareDoorDeps;
  sources?: SourceDoorDeps;
  imports?: ImportDoorDeps;
  diagnostics: DiagnosticsStore;
  invites: InviteDoorDeps;
  briefs: BriefDoorDeps;
  guesses: GuessDoorDeps;
  goals?: GoalDoorDeps;
  entries: EntryDoorDeps;
  /** Account deletion (BE0.7). Absent, the door answers `internal` (and reports it): never a silent 404. */
  account?: AccountDoorDeps;
  /** The podcasts library (BE3.x.lib). Absent, the door answers `internal` (and reports it): never a silent 404. */
  podcasts?: PodcastDoorDeps;
  /** First run's answers and complete (BE2.2b.min). Absent, the doors answer `internal` (and report it): never a silent 404. */
  onboarding?: OnboardingDoorDeps;
  /** "Not right" (BE1.7). Absent, the doors answer `internal` (and report it): never a silent 404. */
  corrections?: CorrectionDoorDeps;
  /** The You tab: sources and search use the shared store; the portrait uses the process's one cache (no override). */
  you?: YouDoorDeps;
  /** Push tokens (BE.devices). Absent, the doors answer `internal` (and report it): never a silent 404. */
  devices?: DeviceDoorDeps;
  /** Writing to Retro, once per clientTurnId (BE.conversation). Absent, the door answers `internal` (and reports it): never a silent 404. */
  conversation?: ConversationDoorDeps;
  /** The journal as threads (changes 6 and 36; migration 041). Absent, the doors answer `internal` (and report it): never a silent 404. */
  threads?: ThreadDoorDeps;
  /** Which kinds Retro may send (contract 07 §5.4; change 52). Absent, the doors answer `internal` (and report it): never a silent 404. */
  notifications?: NotificationDoorDeps;
  /** Retro's voice for short spoken lines (F338). Absent, there is no voice: the door answers `upstream_unavailable`. */
  voice?: VoiceDoorDeps;
  /** Where people start and stop (migration 048). Absent, events are not kept: the door says `keeping: false`. */
  usage?: UsageDoorDeps;
  /** A line to us (migration 052). Absent, the door answers `internal` (and reports it): never a silent 404. */
  feedback?: FeedbackDoorDeps;
}

/**
 * One area's doors on the `/v2` router (P.split.server). `routes` is every
 * `/v2` template `mount` registers, in ids.ts's words (`:id`, `:claimId`), and
 * nothing else: tests/door-groups.test.ts walks the live router and holds the
 * two equal, and diagnostics/ids.ts is the union of every group's list. A new
 * door is one route here and one `router.<method>` in the area's doors.ts; a
 * new area is one file here and one line in groups/index.ts.
 */
export interface DoorGroup {
  readonly name: string;
  readonly routes: readonly string[];
  mount(router: Router, door: DoorFactory, deps: V2RouterDeps): void;
}
