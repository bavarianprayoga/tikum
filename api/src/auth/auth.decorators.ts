import {
  createParamDecorator,
  ExecutionContext,
  SetMetadata,
} from '@nestjs/common';
import type { Request } from 'express';

export interface AuthUser {
  id: string;
  email: string;
}

export type AuthenticatedRequest = Request & { user: AuthUser };

export const IS_PUBLIC = 'isPublic';

/** Skips `JwtAuthGuard` for a route or controller. */
export const Public = () => SetMetadata(IS_PUBLIC, true);

export const ALLOW_WITHOUT_PROFILE = 'allowWithoutProfile';

/** Lets callers without a `profiles` row through `ProfileGuard` (onboarding). */
export const AllowWithoutProfile = () =>
  SetMetadata(ALLOW_WITHOUT_PROFILE, true);

/** The caller set by `JwtAuthGuard`. */
export const CurrentUser = createParamDecorator(
  (_data: unknown, context: ExecutionContext): AuthUser =>
    context.switchToHttp().getRequest<AuthenticatedRequest>().user,
);
