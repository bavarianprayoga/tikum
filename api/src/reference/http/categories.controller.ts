import { Controller, Get, Header } from '@nestjs/common';
import { AllowWithoutProfile } from '../../auth/auth.decorators.js';
import { ReferenceService } from '../reference.service.js';
import { presentCategory } from './category.presenter.js';

@Controller('categories')
export class CategoriesController {
  constructor(private readonly reference: ReferenceService) {}

  /** Onboarding picks interests before `POST /me`, so no profile is needed. */
  @AllowWithoutProfile()
  @Get()
  @Header('Cache-Control', 'private, max-age=86400')
  async list() {
    const categories = await this.reference.listCategories();
    return { items: categories.map(presentCategory) };
  }
}
