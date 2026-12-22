import { Logger } from '@nestjs/common';
import type { Request, Response } from 'express';
import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import type { MockInstance } from 'vitest';
import { requestLog } from './request-log.js';

const USER_ID = '5d1e2f3a-4b5c-4d6e-8f70-8192a3b4c5d6';

describe('requestLog', () => {
  let server: Server;
  let base: string;
  let received: () => void;
  let log: MockInstance<Logger['log']>;

  beforeAll(async () => {
    // Express sets `path` and the auth guard sets `user`; this server stands
    // in for both. /v1/slow never answers.
    server = createServer((req, res) => {
      const { pathname } = new URL(req.url!, 'http://localhost');
      Object.assign(req, {
        path: pathname,
        user: pathname === '/v1/me' ? { id: USER_ID } : undefined,
      });
      requestLog(req as Request, res as Response, () => {
        if (pathname === '/v1/slow') received();
        else res.end('ok');
      });
    });
    await new Promise<void>((resolve) =>
      server.listen(0, '127.0.0.1', resolve),
    );
    base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  });

  afterAll(() => {
    server.closeAllConnections();
    server.close();
  });

  beforeEach(() => {
    log = vi.spyOn(Logger.prototype, 'log').mockImplementation(() => {});
  });

  afterEach(() => log.mockRestore());

  it('logs a finished request without its query, with the user and the request id it returned', async () => {
    const response = await fetch(`${base}/v1/me?q=jl.+sudirman`);
    const id = response.headers.get('X-Request-Id');
    expect(id).toMatch(/^[0-9a-f-]{36}$/);

    await vi.waitFor(() => expect(log).toHaveBeenCalledTimes(1));
    expect(log.mock.calls[0][0]).toMatch(
      new RegExp(`^GET /v1/me 200 \\d+ms user=${USER_ID} request=${id}$`),
    );
  });

  it('logs a request whose client went away before the response', async () => {
    const controller = new AbortController();
    const arrived = new Promise<void>((resolve) => (received = resolve));
    const pending = fetch(`${base}/v1/slow`, {
      signal: controller.signal,
    }).catch(() => undefined);
    await arrived;
    controller.abort();
    await pending;

    await vi.waitFor(() => expect(log).toHaveBeenCalledTimes(1));
    expect(log.mock.calls[0][0]).toMatch(
      /^GET \/v1\/slow - \d+ms user=- request=[0-9a-f-]{36} client closed before the response finished$/,
    );
  });

  it('logs DELETE /me/device-token/{token} without the push token', async () => {
    await fetch(`${base}/v1/me/device-token/fcm%3Asecret-token`);

    await vi.waitFor(() => expect(log).toHaveBeenCalledTimes(1));
    expect(log.mock.calls[0][0]).toMatch(/^GET \/v1\/me\/device-token\/… 200 /);
  });

  it("doesn't log GET /v1/health, which Docker polls", async () => {
    const health = await fetch(`${base}/v1/health`);
    expect(health.headers.get('X-Request-Id')).not.toBeNull();
    await fetch(`${base}/v1/me`);

    await vi.waitFor(() => expect(log).toHaveBeenCalledTimes(1));
    expect(log.mock.calls[0][0]).toMatch(/^GET \/v1\/me /);
  });
});
