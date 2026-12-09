export type CityType = 'kota' | 'kabupaten';

/**
 * The administrative levels of an address in Indonesia: level 2 (city or
 * regency, e.g. Google's "Kota Tangerang Selatan"), level 3 (kecamatan, e.g.
 * "Kecamatan Pondok Aren") and level 4 (kelurahan or desa, e.g. "Pondok
 * Karya"). `null` where the address has no component of that level.
 */
export interface AdministrativeAreas {
  city: string | null;
  district: string | null;
  kelurahan: string | null;
}

export interface City {
  name: string;
  type: CityType;
}

/** Prefixes Google and Kemendagri put before a name; the longer forms first. */
const PREFIX =
  /^(?:kota administrasi\s+|kota adm\.\s*|kota\s+|kabupaten administrasi\s+|kab\.\s*adm\.\s*|kabupaten\s+|kab\.\s*|kecamatan\s+|kec\.\s*)/;

/**
 * Finds the `areas` row for a Google address (docs/backend/api/reference-data.md
 * § Area matching). Names are compared normalised, so
 * Google's "Paku Jaya" matches Kemendagri's "Pakujaya".
 */
export class AreaMatcher {
  /** Lowercase, without the administrative prefix, spaces and punctuation. */
  static normalise(name: string): string {
    return name
      .toLowerCase()
      .trim()
      .replace(PREFIX, '')
      .replace(/[^a-z0-9]/g, '');
  }

  /**
   * The city whose name and type match the level-2 component. The type comes
   * from its prefix, so a name without `Kota` or `Kabupaten` matches nothing:
   * "Tangerang" alone could be the kota or the kabupaten.
   */
  static findCity(level2: string | null, cities: readonly City[]): City | null {
    if (level2 === null) return null;
    const lower = level2.toLowerCase().trim();
    const type: CityType | null = /^kota\s/.test(lower)
      ? 'kota'
      : /^(?:kabupaten\s|kab\.)/.test(lower)
        ? 'kabupaten'
        : null;
    if (type === null) return null;
    const name = AreaMatcher.normalise(level2);
    return (
      cities.find(
        (c) => c.type === type && AreaMatcher.normalise(c.name) === name,
      ) ?? null
    );
  }

  /**
   * The kelurahan named by level 4 among `areas` (the matched city's, or the
   * 6 nearest a dropped pin). Level 3
   * only decides between kelurahan of the same name; if it can't, or nothing
   * matches, the answer is `null` and the host picks from the nearby areas.
   */
  static findArea<T extends { name: string; district: string }>(
    address: AdministrativeAreas,
    areas: readonly T[],
  ): T | null {
    if (address.kelurahan === null) return null;
    const kelurahan = AreaMatcher.normalise(address.kelurahan);
    const named = areas.filter(
      (a) => AreaMatcher.normalise(a.name) === kelurahan,
    );
    if (named.length === 1) return named[0];
    if (named.length === 0 || address.district === null) return null;
    const district = AreaMatcher.normalise(address.district);
    const inDistrict = named.filter(
      (a) => AreaMatcher.normalise(a.district) === district,
    );
    return inDistrict.length === 1 ? inDistrict[0] : null;
  }
}
