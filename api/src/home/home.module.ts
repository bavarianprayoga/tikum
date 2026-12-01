import { Module } from '@nestjs/common';
import { SessionsModule } from '../sessions/sessions.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { HomeQuery } from './data/home.query.js';
import { HomeController } from './http/home.controller.js';
import { HomeService } from './home.service.js';

/**
 * `GET /home` (architecture.md § Module layout): query classes over the
 * `SessionQuery` read model of `SessionsModule`, presented with
 * `UploadsModule`'s URLs. Nothing imports this module.
 */
@Module({
  imports: [SessionsModule, UploadsModule],
  controllers: [HomeController],
  providers: [HomeService, HomeQuery],
})
export class HomeModule {}
