import type {
  AreaRow,
  DistrictRow,
  NearbyAreaRow,
} from '../data/area.repository.js';

/** [District](docs/backend/api/objects.md#district). */
export function presentDistrict(district: DistrictRow) {
  return {
    code: district.code,
    name: district.name,
    city: district.city,
    city_label: district.city_label,
  };
}

/** [Area](docs/backend/api/objects.md#area). */
export function presentArea(area: AreaRow) {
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
export function presentNearbyArea(area: NearbyAreaRow) {
  return { ...presentArea(area), distance_km: area.distance_km };
}
