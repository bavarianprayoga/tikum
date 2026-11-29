# Reference data and places

Categories, areas and the Google Places proxy behind the location picker. All endpoints here are additions to Tabel 3.36. Thesis Tabel 3.4 commits to Places API (Autocomplete, Place Details) and the Geocoding API but lists no operation for them. The flow and matching rules come from the [Notion location resolver](https://app.notion.com/p/415351f1b7de81a396bfd9b3e4c9b3e6).

The Google API key is a server secret (`GOOGLE_MAPS_API_KEY`). The app only holds the Maps SDK key, which is restricted to the app's package name and signing certificate.

## `GET /categories`

```json
{
  "items": [
    { "id": 1, "name": "Sports", "slug": "sports" },
    { "id": 2, "name": "Games", "slug": "games" },
    { "id": 3, "name": "Automotive", "slug": "automotive" },
    { "id": 4, "name": "Food & Drinks", "slug": "food_drinks" },
    { "id": 5, "name": "Entertainment", "slug": "entertainment" },
    { "id": 6, "name": "Creative & Learning", "slug": "creative_learning" },
    { "id": 7, "name": "Others", "slug": "others" }
  ]
}
```

Seeded data ([database.md § Seed data](../database.md#seed-data)). The response is cacheable: `Cache-Control: private, max-age=86400`.

Needs a token but no profile: onboarding shows the interest picker before `POST /me`, so this endpoint never answers `403 PROFILE_REQUIRED`.

**Responses:** `200`. `401 UNAUTHENTICATED`.

## `GET /areas/districts`

Kecamatan list for the Area filter (design decision 11), which matches sessions by kecamatan, and for the Home area picker. Reads table `districts` (*proposed table*, [database.md](../database.md#districts)); items are [District](objects.md#district) objects.

| Param | Notes |
| --- | --- |
| `q` | Optional prefix filter on the kecamatan name, case-insensitive. |

```json
{
  "items": [
    { "code": "36.74.03", "name": "Pondok Aren", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
    { "code": "31.74.06", "name": "Kebayoran Lama", "city": "Jakarta Selatan", "city_label": "South Jakarta" }
  ]
}
```

`code` is the Kemendagri kecamatan code, the primary key of `districts` and the value of `areas.district_code` (the first three segments of `areas.code`). Names alone aren't unique across cities, so search filters by `district_code`.

## `GET /areas/nearby`

The areas nearest a point, ordered by distance to their centre. Used by "Change area" in the location picker. The host may only pick one of these 6 (location resolver §5.5).

| Param | Notes |
| --- | --- |
| `lat`, `lng` | Required. |
| `limit` | 1–6, default 6. |

```json
{
  "items": [
    { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang", "distance_km": 0.6 }
  ]
}
```

Query: `order by center <-> st_point(lng, lat)::geography limit 6` with the GiST index on `areas.center` ([PostGIS KNN `<->`](https://postgis.net/docs/geometry_distance_knn.html)).

## `GET /places/autocomplete`

Suggestions while the host types (screen 6f).

| Param | Notes |
| --- | --- |
| `q` | Required, ≥ 3 characters. The app sends it after a short pause, not on every keystroke. |
| `session_token` | Required UUID. The app generates one per search and reuses it for the `GET /places/{place_id}` call that ends the search, so Google bills the search as one session ([session tokens](https://developers.google.com/maps/documentation/places/web-service/place-session-tokens)). |
| `lat`, `lng` | Optional bias point: the current location, else the centre of the caller's home district. |

Upstream: Autocomplete (New), `POST https://places.googleapis.com/v1/places:autocomplete` with `includedRegionCodes: ["id"]` and a 30 km `locationBias` circle ([Autocomplete (New)](https://developers.google.com/maps/documentation/places/web-service/place-autocomplete)).

```json
{
  "items": [
    { "place_id": "ChIJ…", "primary_text": "GOR Bintaro", "secondary_text": "Jl. Bintaro Utama 3A, Pondok Aren, Tangerang Selatan" }
  ],
  "attribution": "powered_by_google"
}
```

The app shows "powered by Google" under the results (location resolver §9).

**Errors:** `502 UPSTREAM_UNAVAILABLE`.

## `GET /places/{place_id}`

Details for a picked suggestion, plus the area match.

| Param | Notes |
| --- | --- |
| `session_token` | The token from the autocomplete calls. |

Upstream: Place Details (New) with field mask `id,displayName,formattedAddress,shortFormattedAddress,addressComponents,location,googleMapsUri` ([Place Details (New)](https://developers.google.com/maps/documentation/places/web-service/place-details)). Never `*`, which bills the most expensive tier.

```json
{
  "place_id": "ChIJ…",
  "name": "GOR Bintaro",
  "address": "Jl. Bintaro Utama 3A, Pondok Karya, Kec. Pondok Aren, Kota Tangerang Selatan, Banten 15225",
  "location": { "lat": -6.2722, "lng": 106.7183 },
  "google_maps_uri": "https://maps.google.com/?cid=…",
  "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "nearby_areas": [
    { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang", "distance_km": 0.6 }
  ]
}
```

**Area matching** (location resolver §5), implemented in `AreaMatcher`:

1. Read `addressComponents` levels 2 (city or regency), 3 (kecamatan) and 4 (kelurahan). Ignore RT, RW and street numbers.
2. Normalise names: lowercase; strip `Kecamatan`, `Kec.`, `Kota Adm.`, `Kota`, `Kabupaten`, `Kab.`; strip spaces and punctuation.
3. Match the city by name and type (`kota` or `kabupaten`, *proposed column* `districts.city_type`). Without the type, Kota Tangerang and Kabupaten Tangerang look the same.
4. Match the kelurahan within that city. If two share a name, use the kecamatan to choose.
5. No match: `area` is `null` and the host must pick one of `nearby_areas` before saving.

`name` and `address` pre-fill editable fields. Google content other than `place_id` isn't cached server-side (Places policies, location resolver §9). Sessions store what the host confirmed.

**Errors:** `404 NOT_FOUND` (unknown `place_id`), `502 UPSTREAM_UNAVAILABLE`.

## `GET /places/reverse-geocode`

Address and area for a dragged pin (screen 6e). The app calls it once the pin stops moving.

| Param | Notes |
| --- | --- |
| `lat`, `lng` | Required. |

Upstream: Geocoding API reverse geocoding, `language=id` ([reverse geocoding](https://developers.google.com/maps/documentation/geocoding/requests-reverse-geocoding)).

```json
{
  "address": "Jl. Bintaro Utama 3A, Pondok Karya, Kec. Pondok Aren, Kota Tangerang Selatan, Banten 15225",
  "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "nearby_areas": []
}
```

A dropped pin has no `place_id`. The host types the venue name.

**Errors:** `502 UPSTREAM_UNAVAILABLE`.

## Google usage and cost

| Step | API | Billing tier | Free per month |
| --- | --- | --- | --- |
| Typing a search | Autocomplete (New) | Autocomplete Requests | 10,000 |
| Picking a suggestion | Place Details (New) | Place Details Pro (`displayName`) | 5,000 |
| Dragging the pin | Geocoding (reverse) | Geocoding | 10,000 |

Figures from the location resolver page. Check [Google Maps Platform pricing](https://developers.google.com/maps/billing-and-pricing/pricing) before launch. The API sets a 3 s timeout on each upstream call.
