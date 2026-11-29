import { Module } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import type { AppConfigService } from '../config/env.js';
import { AreaRepository } from './data/area.repository.js';
import { CategoryRepository } from './data/category.repository.js';
import { PlacesProvider } from './domain/places-provider.js';
import { ReverseGeocoder } from './domain/reverse-geocoder.js';
import { AreasController } from './http/areas.controller.js';
import { CategoriesController } from './http/categories.controller.js';
import { PlacesController } from './http/places.controller.js';
import { GooglePlacesProvider } from './infra/google-places-provider.js';
import { OpenCageReverseGeocoder } from './infra/opencage-reverse-geocoder.js';
import { ReferenceService } from './reference.service.js';

@Module({
  controllers: [CategoriesController, AreasController, PlacesController],
  providers: [
    ReferenceService,
    CategoryRepository,
    AreaRepository,
    GooglePlacesProvider,
    { provide: PlacesProvider, useExisting: GooglePlacesProvider },
    {
      provide: ReverseGeocoder,
      inject: [ConfigService, GooglePlacesProvider],
      useFactory: (config: AppConfigService, google: GooglePlacesProvider) =>
        config.get('REVERSE_GEOCODER', { infer: true }) === 'opencage'
          ? new OpenCageReverseGeocoder(config)
          : google,
    },
  ],
  // Sessions check categories, the areas near a pin and a picked place's area.
  exports: [CategoryRepository, AreaRepository, ReferenceService],
})
export class ReferenceModule {}
