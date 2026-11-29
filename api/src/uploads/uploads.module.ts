import { Module } from '@nestjs/common';
import { ObjectStorage } from './domain/object-storage.js';
import { SupabaseObjectStorage } from './infra/supabase-object-storage.js';
import { UploadsService } from './uploads.service.js';

@Module({
  providers: [
    UploadsService,
    { provide: ObjectStorage, useClass: SupabaseObjectStorage },
  ],
  exports: [UploadsService],
})
export class UploadsModule {}
