import { Module } from '@nestjs/common';
import { JobsModule } from '../jobs/jobs.module.js';
import { StorageObjectRepository } from './data/storage-object.repository.js';
import { ObjectStorage } from './domain/object-storage.js';
import { SupabaseObjectStorage } from './infra/supabase-object-storage.js';
import { UploadsService } from './uploads.service.js';

/** `JobsModule` runs the `storage-orphans` worker; it imports no feature module. */
@Module({
  imports: [JobsModule],
  providers: [
    UploadsService,
    StorageObjectRepository,
    { provide: ObjectStorage, useClass: SupabaseObjectStorage },
  ],
  exports: [UploadsService],
})
export class UploadsModule {}
