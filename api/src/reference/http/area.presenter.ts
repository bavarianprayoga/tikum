import { z } from 'zod';
import type {
  AreaRow,
  DistrictRow,
  NearbyAreaRow,
} from '../data/area.repository.js';

/** [District](docs/backend/api/objects.md#district). */
export const districtSchema = z
  .strictObject({
    code: z.string(),
    name: z.string(),
    city: z.string(),
    city_label: z.string(),
  })
  .meta({ id: 'District' });

/** [Area](docs/backend/api/objects.md#area). */
export const areaSchema = z
  .strictObject({
    id: z.int(),
    name: z.string(),
    district: z.string(),
    district_code: z.string(),
    city: z.string(),
    city_label: z.string(),
  })
  .meta({ id: 'Area' });

/** An Area with its computed `distance_km` (`GET /areas/nearby`, `nearby_areas`). */
export const nearbyAreaSchema = areaSchema.extend({ distance_km: z.number() });

/** [District](docs/backend/api/objects.md#district). */
export function presentDistrict(
  district: DistrictRow,
): z.infer<typeof districtSchema> {
  return {
    code: district.code,
    name: district.name,
    city: district.city,
    city_label: district.city_label,
  };
}

/** [Area](docs/backend/api/objects.md#area). */
export function presentArea(area: AreaRow): z.infer<typeof areaSchema> {
  return {
    id: area.id,
    name: area.name,
    district: area.district,
    district_code: area.district_code,
    city: area.city,
    city_label: area.city_label,
  };
}

/** An Area with its computed `distance_km` (`GET /areas/nearby`, `nearby_areas`). */
export function presentNearbyArea(
  area: NearbyAreaRow,
): z.infer<typeof nearbyAreaSchema> {
  return { ...presentArea(area), distance_km: area.distance_km };
}
