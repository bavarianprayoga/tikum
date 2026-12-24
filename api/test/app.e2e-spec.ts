import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from './../src/app.module.js';
import { setupApp } from './../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';

describe('App (e2e)', () => {
  let app: INestApplication<App>;

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
  });

  afterAll(async () => {
    await app.close();
  });

  it('GET /v1/health answers ok when the database is reachable', () => {
    return request(app.getHttpServer())
      .get('/v1/health')
      .expect(200, { status: 'ok' });
  });

  it('GET /s/:id rejects an id that is not a UUID', () => {
    return request(app.getHttpServer()).get('/s/%3Cscript%3E').expect(400);
  });

  it('GET /s/:id of an unknown session names none and has no preview', async () => {
    const res = await request(app.getHttpServer())
      .get('/s/0b6f3c1e-8a2d-4c5e-9f10-2a3b4c5d6e7f')
      .expect(200);
    expect(res.text).toContain('Someone shared a Tikum session with you');
    expect(res.text).not.toContain('og:');
  });

  it('GET /s/category/:file serves a category photo, cached for a day', async () => {
    const res = await request(app.getHttpServer())
      .get('/s/category/sports.jpg')
      .expect(200)
      .expect('Content-Type', 'image/jpeg')
      .expect('Cache-Control', 'public, max-age=86400');
    expect((res.body as Buffer).subarray(0, 2)).toEqual(
      Buffer.from([0xff, 0xd8]),
    );
  });

  it('GET /s/category/:file serves only the category photos', () => {
    return request(app.getHttpServer())
      .get('/s/category/..%2F..%2Fpackage.json')
      .expect(400);
  });

  it('GET /u/:id opens the profile in the app, without sign-in', async () => {
    const id = '0b6f3c1e-8a2d-4c5e-9f10-2a3b4c5d6e7f';
    const res = await request(app.getHttpServer())
      .get(`/u/${id}`)
      .expect(200)
      .expect('Content-Type', 'text/html; charset=utf-8');
    expect(res.text).toContain(
      `intent://app/u/${id}#Intent;scheme=tikum;package=com.tikum.tikum;end`,
    );
    await request(app.getHttpServer()).get('/u/%3Cscript%3E').expect(400);
  });

  it('every response carries its own X-Request-Id, errors included', async () => {
    const uuid =
      /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
    const ok = await request(app.getHttpServer())
      .get('/s/0b6f3c1e-8a2d-4c5e-9f10-2a3b4c5d6e7f')
      .expect(200)
      .expect('X-Request-Id', uuid);
    const rejected = await request(app.getHttpServer())
      .get('/v1/me')
      .expect(401)
      .expect('X-Request-Id', uuid);
    expect(rejected.headers['x-request-id']).not.toBe(
      ok.headers['x-request-id'],
    );
  });

  it('an unknown route answers 404 NOT_FOUND with the error body', () => {
    return request(app.getHttpServer()).get('/v1/nope').expect(404, {
      statusCode: 404,
      error: 'Not Found',
      code: 'NOT_FOUND',
      message: 'Cannot GET /v1/nope',
    });
  });
});
