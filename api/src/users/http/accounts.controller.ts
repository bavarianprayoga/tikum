import { Body, Controller, HttpCode, Post, UseGuards } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import { ThrottlerGuard } from '@nestjs/throttler';
import { z } from 'zod';
import { Public } from '../../auth/auth.decorators.js';
import type { AccountKind } from '../domain/profile.js';
import { UsersService } from '../users.service.js';

const lookupSchema = z.strictObject({
  email: z.string().trim().pipe(z.email()),
});

const lookupResponseSchema = z.strictObject({
  account: z.enum(['none', 'password', 'google']),
});

/**
 * docs/backend/api/me.md § POST /accounts/lookup. Before sign-in, so no
 * token; `ThrottlerGuard` limits each client address (UsersModule).
 */
@Public()
@UseGuards(ThrottlerGuard)
@Controller('accounts')
export class AccountsController {
  constructor(private readonly users: UsersService) {}

  @Post('lookup')
  @HttpCode(200)
  @ApiOkResponse({ standardSchema: lookupResponseSchema })
  async lookup(
    @Body({ schema: lookupSchema }) body: z.infer<typeof lookupSchema>,
  ): Promise<{ account: AccountKind }> {
    return { account: await this.users.lookupAccount(body.email) };
  }
}
