# Eidola

Eidola is an iPhone app for photographing faces and patterns in everyday objects.

- `iphone/` contains the native SwiftUI client, its simulator tests and TestFlight delivery instructions.
- `api/` contains the Express API deployed to Vercel, SQL migrations and integration tests. Run `npm ci` and `npm run build` here. For integration tests, run `npm run migrate` and `npm run test:integration` with `POSTGRES_URL` pointing to a disposable local PostGIS database named `eidola_integration`.
- `supabase/` contains the Edge Function for private media storage and delivery.
- `landing/` is the public site. Serve this directory directly with a static server, or deploy it as the Vercel project root on eidola.io. Its routing configuration preserves Apple's domain association, sign-in callbacks and shared discovery links. The API deploys separately.
