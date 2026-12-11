import { ValidationFailed } from '../../common/domain-error.js';
import {
  REASON_PHRASES,
  REPORT_REASONS,
  Report,
  type ReportTargetType,
} from './report.js';

const REPORTER = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const OTHER = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';
const TARGET = '1b4f7d3e-8c2a-4a1f-9e6d-3c0b5f8a2d44';

const file = (
  type: ReportTargetType,
  reason: string,
  authorId: string,
  id = TARGET,
) =>
  Report.file(
    {
      reporterId: REPORTER,
      target: { type, id },
      reason,
      details: null,
      hideSession: false,
    },
    authorId,
  );

const issuesOf = (fn: () => unknown) => {
  try {
    fn();
  } catch (error) {
    expect(error).toBeInstanceOf(ValidationFailed);
    return (error as ValidationFailed).extra.issues as { path: string[] }[];
  }
  throw new Error('expected ValidationFailed');
};

describe('Report.file', () => {
  it("accepts each target's own reason codes", () => {
    expect(() => file('session', 'wrong_category', OTHER)).not.toThrow();
    expect(() =>
      file('user', 'asked_for_more_than_listed_fee', TARGET),
    ).not.toThrow();
    expect(() => file('user', 'no_show', TARGET)).not.toThrow();
    expect(() => file('message', 'spam_or_scam', OTHER)).not.toThrow();
  });

  it("refuses another target's reason code on reason", () => {
    expect(issuesOf(() => file('session', 'spam_or_scam', OTHER))).toEqual([
      expect.objectContaining({ path: ['reason'] }),
    ]);
    expect(issuesOf(() => file('user', 'wrong_category', TARGET))).toEqual([
      expect.objectContaining({ path: ['reason'] }),
    ]);
    expect(
      issuesOf(() => file('message', 'misleading_session_details', OTHER)),
    ).toEqual([expect.objectContaining({ path: ['reason'] })]);
  });

  it('refuses reporting oneself, one’s own message or a session one hosts, on the target field', () => {
    expect(
      issuesOf(() => file('user', 'something_else', REPORTER, REPORTER)),
    ).toEqual([expect.objectContaining({ path: ['user_id'] })]);
    expect(issuesOf(() => file('message', 'something_else', REPORTER))).toEqual(
      [expect.objectContaining({ path: ['message_id'] })],
    );
    expect(issuesOf(() => file('session', 'something_else', REPORTER))).toEqual(
      [expect.objectContaining({ path: ['session_id'] })],
    );
  });
});

describe('REASON_PHRASES', () => {
  it('has the warning phrase of every reason code a report accepts', () => {
    const codes = Object.values(REPORT_REASONS).flat();
    expect(codes.filter((code) => !REASON_PHRASES[code])).toEqual([]);
  });
});
