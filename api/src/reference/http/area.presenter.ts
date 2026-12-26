import { z } from 'zod';
import type { AreaRow, DistrictRow } from '../data/area.repository.js';

/** [District](docs/backend/api/objects.md#district). */
export const districtSchema = z
  .strictObject({
    code: z.string(),
    name: z.string(),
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
    city_label: z.string(),
  })
  .meta({ id: 'Area' });

export function presentDistrict(
  district: DistrictRow,
): z.infer<typeof districtSchema> {
  return {
    code: district.code,
    name: district.name,
    city_label: district.city_label,
  };
}

export function presentArea(area: AreaRow): z.infer<typeof areaSchema> {
  return {
    id: area.id,
    name: area.name,
    district: area.district,
    district_code: area.district_code,
    city_label: area.city_label,
  };
}
