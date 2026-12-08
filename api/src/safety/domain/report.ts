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
export const REPORT_REASONS: Record<ReportTargetType, readonly string[]> = {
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
};

export interface ReportState {
  reporterId: string;
  target: ReportTarget;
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

/** Laporan (architecture.md § Domain model): a new report, `pending` until an admin reviews it. */
export class Report {
  private constructor(private readonly state: ReportState) {}

  /**
   * Files a report (social.md § POST /reports): `reason` is one of the
   * target type's codes, and nobody reports themselves, their own message
   * or a session they host (`hide_session` only on a session is checked
   * with the body). `authorId` is the target's user: the user, the
   * message's sender, or the session's host.
   */
  static file(state: ReportState, authorId: string): Report {
    const { target } = state;
    const issues: ValidationIssue[] = [];
    if (!REPORT_REASONS[target.type].includes(state.reason))
      issues.push({
        path: ['reason'],
        code: 'custom',
        message: `reason must be one of ${REPORT_REASONS[target.type].join(', ')}`,
      });
    if (authorId === state.reporterId)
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
    return new Report({ ...state });
  }

  toState(): ReportState {
    return { ...this.state, target: { ...this.state.target } };
  }
}
