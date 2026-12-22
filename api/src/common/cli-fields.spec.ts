import { fields } from './cli-fields.js';

describe('fields', () => {
  it("keeps a reporter's text from adding lines or terminal escapes to show-report", () => {
    const details = 'Late\n\nOffender: @victim\u001b[8m\u009b2K\u202e é👍🏽';
    expect(
      fields([
        ['Reporter', '@raka'],
        ['Details', details],
      ]),
    ).toBe(
      '  Reporter  @raka\n' +
        '  Details   Late\\u000a\\u000aOffender: @victim\\u001b[8m\\u009b2K\\u202e é👍🏽',
    );
  });
});
