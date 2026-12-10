export type CityOption = { label: string; lat: number; lon: number }

// The weather service falls back to the same entry when no city is saved (SettingsCity.newYork).
export const DEFAULT_CITY: CityOption = { label: 'New York', lat: 40.7128, lon: -74.006 }

export const CITIES: CityOption[] = [
  { label: 'Amsterdam', lat: 52.3676, lon: 4.9041 },
  { label: 'Atlanta', lat: 33.749, lon: -84.388 },
  { label: 'Austin', lat: 30.2672, lon: -97.7431 },
  { label: 'Bengaluru', lat: 12.9716, lon: 77.5946 },
  { label: 'Berlin', lat: 52.52, lon: 13.405 },
  { label: 'Boston', lat: 42.3601, lon: -71.0589 },
  { label: 'Chennai', lat: 13.0827, lon: 80.2707 },
  { label: 'Chicago', lat: 41.8781, lon: -87.6298 },
  { label: 'Dallas', lat: 32.7767, lon: -96.797 },
  { label: 'Delhi', lat: 28.6139, lon: 77.209 },
  { label: 'Denver', lat: 39.7392, lon: -104.9903 },
  { label: 'Dubai', lat: 25.2048, lon: 55.2708 },
  { label: 'Hong Kong', lat: 22.3193, lon: 114.1694 },
  { label: 'Houston', lat: 29.7604, lon: -95.3698 },
  { label: 'London', lat: 51.5074, lon: -0.1278 },
  { label: 'Los Angeles', lat: 34.0522, lon: -118.2437 },
  { label: 'Miami', lat: 25.7617, lon: -80.1918 },
  { label: 'Mumbai', lat: 19.076, lon: 72.8777 },
  DEFAULT_CITY,
  { label: 'Paris', lat: 48.8566, lon: 2.3522 },
  { label: 'Philadelphia', lat: 39.9526, lon: -75.1652 },
  { label: 'San Francisco', lat: 37.7749, lon: -122.4194 },
  { label: 'São Paulo', lat: -23.5505, lon: -46.6333 },
  { label: 'Seattle', lat: 47.6062, lon: -122.3321 },
  { label: 'Singapore', lat: 1.3521, lon: 103.8198 },
  { label: 'Sydney', lat: -33.8688, lon: 151.2093 },
  { label: 'Tokyo', lat: 35.6762, lon: 139.6503 },
  { label: 'Toronto', lat: 43.6532, lon: -79.3832 },
  { label: 'Washington DC', lat: 38.9072, lon: -77.0369 },
]

// A saved city counts as a list entry when the name matches and it is within about 10 km.
export const findCity = (c: CityOption) =>
  CITIES.find((o) => o.label === c.label && Math.abs(o.lat - c.lat) < 0.1 && Math.abs(o.lon - c.lon) < 0.1)
