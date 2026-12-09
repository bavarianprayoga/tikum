import { AreaMatcher, type City } from './area-matcher.js';

const CITIES: City[] = [
  { name: 'Tangerang', type: 'kota' },
  { name: 'Tangerang', type: 'kabupaten' },
  { name: 'Tangerang Selatan', type: 'kota' },
  { name: 'Jakarta Selatan', type: 'kota' },
  { name: 'Kepulauan Seribu', type: 'kabupaten' },
];

describe('AreaMatcher', () => {
  describe('findCity', () => {
    it('tells Kota Tangerang from Kabupaten Tangerang by the prefix', () => {
      expect(AreaMatcher.findCity('Kota Tangerang', CITIES)).toEqual({
        name: 'Tangerang',
        type: 'kota',
      });
      expect(AreaMatcher.findCity('Kabupaten Tangerang', CITIES)).toEqual({
        name: 'Tangerang',
        type: 'kabupaten',
      });
      expect(AreaMatcher.findCity('Kab. Tangerang', CITIES)).toEqual({
        name: 'Tangerang',
        type: 'kabupaten',
      });
    });

    it('accepts Kota Adm. and Kota Administrasi for Jakarta', () => {
      for (const name of [
        'Kota Adm. Jakarta Selatan',
        'Kota Administrasi Jakarta Selatan',
        'Kota Jakarta Selatan',
      ])
        expect(AreaMatcher.findCity(name, CITIES)).toEqual({
          name: 'Jakarta Selatan',
          type: 'kota',
        });
    });

    it('accepts Kabupaten Administrasi and Kab. Adm. for Kepulauan Seribu', () => {
      // Google's level 2 there, checked on 9 Dec 2026.
      for (const name of [
        'Kabupaten Administrasi Kepulauan Seribu',
        'Kab. Adm. Kepulauan Seribu',
        'Kabupaten Kepulauan Seribu',
      ])
        expect(AreaMatcher.findCity(name, CITIES)).toEqual({
          name: 'Kepulauan Seribu',
          type: 'kabupaten',
        });
    });

    it('matches nothing for a name without a type prefix, an unknown city or no level 2', () => {
      expect(AreaMatcher.findCity('Tangerang', CITIES)).toBeNull();
      expect(AreaMatcher.findCity('Kota Bandung', CITIES)).toBeNull();
      expect(AreaMatcher.findCity(null, CITIES)).toBeNull();
    });

    // Basis path test (white-box): FC-6 in the test plan.
    it('FC-6 matches nothing for a kabupaten that is not in the list', () => {
      expect(AreaMatcher.findCity('Kabupaten Bogor', CITIES)).toBeNull();
    });
  });

  describe('findArea', () => {
    const areas = [
      { id: 1, name: 'Pakujaya', district: 'Serpong Utara' },
      { id: 2, name: 'Pondok Jaya', district: 'Pondok Aren' },
      { id: 3, name: 'Sukamaju', district: 'Cisauk' },
      { id: 4, name: 'Sukamaju', district: 'Kelapa Dua' },
    ];

    it('absorbs spelling differences such as Paku Jaya vs Pakujaya', () => {
      expect(
        AreaMatcher.findArea(
          {
            city: 'Kota Tangerang Selatan',
            district: 'Kecamatan Serpong Utara',
            kelurahan: 'Paku Jaya',
          },
          areas,
        ),
      ).toMatchObject({ id: 1 });
    });

    it('uses the kecamatan, with its Kecamatan or Kec. prefix, to choose between same-named kelurahan', () => {
      expect(
        AreaMatcher.findArea(
          {
            city: null,
            district: 'Kecamatan Kelapa Dua',
            kelurahan: 'Sukamaju',
          },
          areas,
        ),
      ).toMatchObject({ id: 4 });
      expect(
        AreaMatcher.findArea(
          { city: null, district: 'Kec. Cisauk', kelurahan: 'Sukamaju' },
          areas,
        ),
      ).toMatchObject({ id: 3 });
    });

    it('answers null when the kecamatan cannot resolve a duplicate', () => {
      expect(
        AreaMatcher.findArea(
          { city: null, district: 'Kecamatan Serpong', kelurahan: 'Sukamaju' },
          areas,
        ),
      ).toBeNull();
      expect(
        AreaMatcher.findArea(
          { city: null, district: null, kelurahan: 'Sukamaju' },
          areas,
        ),
      ).toBeNull();
    });

    it('answers null without level 4 or for an unknown kelurahan', () => {
      expect(
        AreaMatcher.findArea(
          { city: null, district: 'Kecamatan Pondok Aren', kelurahan: null },
          areas,
        ),
      ).toBeNull();
      expect(
        AreaMatcher.findArea(
          { city: null, district: null, kelurahan: 'Cipulir' },
          areas,
        ),
      ).toBeNull();
    });
  });
});
