import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from './../src/app.module.js';
import { setupApp } from './../src/app.setup.js';

describe('App (e2e)', () => {
  let app: INestApplication<App>;

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    app = moduleFixture.createNestApplication();
    setupApp(app);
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

  it('an unknown route answers 404 NOT_FOUND with the error body', () => {
    return request(app.getHttpServer()).get('/v1/nope').expect(404, {
      statusCode: 404,
      error: 'Not Found',
      code: 'NOT_FOUND',
      message: 'Cannot GET /v1/nope',
    });
  });
});
