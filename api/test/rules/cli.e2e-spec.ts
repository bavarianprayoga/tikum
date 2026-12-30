import { randomUUID } from 'node:crypto';
import {
  as,
  befriend,
  createSession,
  db,
  onboarded,
  startApp,
  stopApp,
} from '../harness.js';

const MARK = 'forged';
/** Clears the screen, turns the line around and starts one of its own. */
const HOSTILE = `${MARK}\u001b[2J\u202e\r\n${MARK}`;

/** What `pnpm cli <args>` prints. */
async function cli(...args: string[]): Promise<string> {
  const printed: string[] = [];
  const spy = vi
    .spyOn(console, 'log')
    .mockImplementation((line) => void printed.push(line as string));
  const { argv } = process;
  process.argv = ['node', 'cli.js', ...args];
  // The file runs when it's imported, and a query makes it a new import.
  const file = `${import.meta.dirname}/../../src/cli.ts?${randomUUID()}`;
  await import(/* @vite-ignore */ file);
  process.argv = argv;
  spy.mockRestore();
  return printed.join('\n');
}

describe('What a moderator sees of what users wrote (e2e)', () => {
  beforeAll(() => startApp());
  afterAll(stopApp);

  it('is one line without control characters, wherever it is from', async () => {
    const [reporter, offender] = await Promise.all([
      onboarded({ name: HOSTILE }),
      onboarded({ name: HOSTILE }),
    ]);
    await befriend(reporter, offender);
    const session = await createSession(offender, {
      name: HOSTILE,
      place_name: HOSTILE,
      address: HOSTILE,
    });
    const { body: group } = await as(offender).post('/v1/chats', {
      type: 'group',
      name: HOSTILE,
      member_ids: [reporter.id],
    });
    const { body: message } = await as(offender).post(
      `/v1/chats/${group.id}/messages`,
      { id: randomUUID(), content: HOSTILE },
    );
    for (const target of [
      { user_id: offender.id },
      { session_id: session.id },
      { message_id: message.id },
    ])
      await as(reporter)
        .post('/v1/reports', {
          ...target,
          reason: 'something_else',
          details: HOSTILE,
        })
        .expect(204);
    const reports = await db
      .selectFrom('reports')
      .select('id')
      .where('reporter_id', '=', reporter.id)
      .execute();

    let printed = await cli('list-reports');
    for (const { id } of reports)
      printed += `\n${await cli('show-report', id)}`;
    expect(printed).toContain(MARK);
    const lines = printed.split('\n');
    expect(
      lines.filter(
        (line) =>
          line.startsWith(MARK) ||
          /[\p{Cc}\p{Zl}\p{Zp}\p{Bidi_Control}]/u.test(line),
      ),
    ).toEqual([]);
  });
});
