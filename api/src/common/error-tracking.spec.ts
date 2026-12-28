import { Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { ExecutionContextHost } from '@nestjs/core/helpers/execution-context-host.js';
import { close, getClient } from '@sentry/nestjs';
import type { AppConfigService } from '../config/env.js';
import { DomainError, UpstreamUnavailable } from './domain-error.js';
import { initErrorTracking } from './error-tracking.js';
import { AllExceptionsFilter } from './exception.filter.js';

const USER_ID = '4f46973f-0a51-4b1c-9d5e-2f1f0f6f7a10';

/** The events that would go to Sentry when the filter handles `exceptions` in turn. */
async function eventsFor(...exceptions: unknown[]): Promise<unknown[]> {
  const events: unknown[] = [];
  // Port 9 of the loopback address: nothing is listening.
  initErrorTracking(
    new ConfigService({
      SENTRY_DSN: 'http://key@127.0.0.1:9/1',
    }) as AppConfigService,
  );
  getClient()!.on('beforeSendEvent', (event) => {
    events.push(JSON.parse(JSON.stringify(event)));
  });
  const request = {
    method: 'PATCH',
    path: `/v1/users/${USER_ID}`,
    originalUrl: `/v1/users/${USER_ID}?q=search+text`,
    query: { q: 'search text' },
    route: { path: '/v1/users/:id' },
    ip: '203.0.113.7',
    headers: { authorization: 'Bearer access-token' },
    body: { bio: 'request body' },
    user: { id: USER_ID, email: 'raka@example.com' },
  };
  const response = {
    getHeader: () => 'request-id-1',
    status: () => response,
    json: () => response,
  };
  for (const exception of exceptions)
    new AllExceptionsFilter().catch(
      exception,
      new ExecutionContextHost([request, response]),
    );
  await close(500);
  return events;
}

describe('error tracking', () => {
  beforeEach(() => {
    vi.spyOn(Logger.prototype, 'error').mockImplementation(() => {});
  });

  afterEach(() => vi.restoreAllMocks());

  it('sends an unexpected error with its route and request id, and nothing about the user or the request', async () => {
    const events = await eventsFor(new Error('boom'));

    expect(events).toHaveLength(1);
    expect(events[0]).toMatchObject({
      exception: { values: [{ type: 'Error', value: 'boom' }] },
      tags: { route: 'PATCH /v1/users/:id', request_id: 'request-id-1' },
    });
    const sent = JSON.stringify(events[0]);
    for (const personal of [
      USER_ID,
      'raka@example.com',
      '203.0.113.7',
      'access-token',
      'search text',
      'search+text',
    ])
      expect(sent).not.toContain(personal);
    expect(events[0]).not.toHaveProperty('request');
    expect(events[0]).not.toHaveProperty('user');
    expect(events[0]).not.toHaveProperty('breadcrumbs');
  });

  it("doesn't send an expected error", async () => {
    expect(
      await eventsFor(new DomainError(404, 'NOT_FOUND', 'No such session')),
    ).toEqual([]);
  });

  // A dead Google key and an unreachable Auth key set answered 502 to
  // everyone, and nobody was told.
  it('sends an upstream outage once a minute for each service, not once per request', async () => {
    const down = (service: string) => new UpstreamUnavailable(service);
    expect(await eventsFor(down('Google'))).toMatchObject([
      {
        exception: { values: [{ value: 'Google' }] },
        tags: { route: 'PATCH /v1/users/:id', request_id: 'request-id-1' },
      },
    ]);
    // In the same minute, only the other service is new.
    expect(await eventsFor(down('Google'), down('Auth'))).toMatchObject([
      { exception: { values: [{ value: 'Auth' }] } },
    ]);

    vi.spyOn(Date, 'now').mockReturnValue(Date.now() + 60_000);
    expect(await eventsFor(down('Google'))).toHaveLength(1);
  });
});
