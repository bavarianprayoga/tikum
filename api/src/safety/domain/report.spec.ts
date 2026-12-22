import { REASON_PHRASES, REPORT_REASONS } from './report.js';

describe('REASON_PHRASES', () => {
  it('has the warning phrase of every reason code a report accepts', () => {
    const codes = Object.values(REPORT_REASONS).flat();
    expect(codes.filter((code) => !REASON_PHRASES[code])).toEqual([]);
  });
});
