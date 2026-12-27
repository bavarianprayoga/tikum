import {
  DomainError,
  ValidationFailed,
  type ValidationIssue,
} from '../../common/domain-error.js';

export type ReportTargetType = 'message' | 'session' | 'user';

export interface ReportTarget {
  type: ReportTargetType;
  id: string;
}

/** The `reason` codes per target (social.md § POST /reports, labels from the report sheet). */
export const REPORT_REASONS = {
  session: [
    'misleading_or_fake',
    'spam_or_advertising',
    'unsafe_or_illegal',
    'wrong_category',
    'something_else',
  ],
  user: [
    'no_show',
    'asked_for_more_than_listed_fee',
    'harassment_or_unsafe_behaviour',
    'misleading_session_details',
    'something_else',
  ],
  message: [
    'sexual_or_violent_content',
    'spam_or_scam',
    'harassment_or_unsafe_behaviour',
    'asks_for_personal_or_payment_details',
    'something_else',
  ],
} as const satisfies Record<ReportTargetType, readonly string[]>;

export type ReportReason = (typeof REPORT_REASONS)[ReportTargetType][number];

/**
 * A report decision of `cli.ts review-report` (social.md § Reviewing
 * reports). Every decision but `none` removes the content and gives the
 * offender a strike.
 */
export type ReviewDecision =
  | { type: 'none' }
  | { type: 'warn' }
  | { type: 'suspend'; days: number }
  | { type: 'ban' };

/** `account_warning`'s `{reason}` for every `reason` code (social.md § Reviewing reports). */
export const REASON_PHRASES: Record<ReportReason, string> = {
  sexual_or_violent_content: 'sexual or violent content',
  spam_or_scam: 'spam or scams',
  harassment_or_unsafe_behaviour: 'harassment or unsafe behaviour',
  asks_for_personal_or_payment_details:
    'asking for personal or payment details',
  misleading_or_fake: 'misleading or fake details',
  spam_or_advertising: 'spam or advertising',
  unsafe_or_illegal: 'unsafe or illegal activity',
  wrong_category: 'using the wrong category',
  no_show: 'not showing up',
  asked_for_more_than_listed_fee: 'asking for more than the listed fee',
  misleading_session_details: 'misleading session details',
  something_else: 'breaking our guidelines',
};

export interface ReportState {
  reporterId: string;
  target: ReportTarget;
  /** The user it holds against: the user, the message's sender, or the session's host. */
  offenderId: string;
  reason: string;
  details: string | null;
  hideSession: boolean;
}

/** The target doesn't exist or the caller may not see it (social.md § POST /reports). */
export class ReportTargetNotFound extends DomainError {
  constructor(target: ReportTargetType) {
    super(
      404,
      'NOT_FOUND',
      `${target[0].toUpperCase()}${target.slice(1)} not found`,
    );
  }
}

/** Laporan (architecture.md § Domain model): a new report, `pending` until the development team reviews it. */
export class Report {
  private constructor(private readonly state: ReportState) {}

  /**
   * Files a report (social.md § POST /reports): `reason` is one of the
   * target type's codes, and nobody reports themselves, their own message
   * or a session they host (`hide_session` only on a session is checked
   * with the body).
   */
  static file(state: ReportState): Report {
    const { target } = state;
    const reasons: readonly string[] = REPORT_REASONS[target.type];
    const issues: ValidationIssue[] = [];
    if (!reasons.includes(state.reason))
      issues.push({
        path: ['reason'],
        code: 'custom',
        message: `reason must be one of ${reasons.join(', ')}`,
      });
    if (state.offenderId === state.reporterId)
      issues.push({
        path: [`${target.type}_id`],
        code: 'custom',
        message: {
          user: "You can't report yourself",
          message: "You can't report your own message",
          session: "You can't report a session you host",
        }[target.type],
      });
    if (issues.length) throw new ValidationFailed(issues);
    return new Report(state);
  }

  toState(): Readonly<ReportState> {
    return this.state;
  }
}
