import { Controller, Get, Header } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { AllowWithoutProfile } from '../../auth/auth.decorators.js';
import { ReferenceService } from '../reference.service.js';
import { presentCategory } from './category.presenter.js';
import { listCategoriesResponseSchema } from './reference.schemas.js';

@Controller('categories')
export class CategoriesController {
  constructor(private readonly reference: ReferenceService) {}

  /** Onboarding picks interests before `POST /me`, so no profile is needed. */
  @AllowWithoutProfile()
  @Get()
  @Header('Cache-Control', 'private, max-age=86400')
  @ApiOkResponse({ standardSchema: listCategoriesResponseSchema })
  async list(): Promise<z.infer<typeof listCategoriesResponseSchema>> {
    const categories = await this.reference.listCategories();
    return { items: categories.map(presentCategory) };
  }
}
