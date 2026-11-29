import { Module } from '@nestjs/common';
import { CategoryRepository } from './data/category.repository.js';
import { CategoriesController } from './http/categories.controller.js';
import { ReferenceService } from './reference.service.js';

@Module({
  controllers: [CategoriesController],
  providers: [ReferenceService, CategoryRepository],
})
export class ReferenceModule {}
