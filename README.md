# Codenames

This repository supports the original Laravel application and a standalone Vue build of the same game. The standalone game runs in one browser without a PHP server.

## Run the standalone game

```bash
npm ci
npm run dev:static
```

To build and preview the static site:

```bash
npm run build:static
npm run preview:static
```

## Deploy to GitHub Pages

In the fork's **Settings → Pages**, choose **GitHub Actions** as the publishing source. Pushes to `main` then test, build, and deploy the standalone game. The workflow can also be started manually from the Actions tab.

The workflow uses the repository name as the Vite base path. For this fork, the expected project-site URL is `https://josiah-williams2024.github.io/VibeArcade-CodeNames/` after a successful deployment. If using a custom domain or a user/organization root site, change the workflow's `--base` to `/`.

Shared-screen play works without Supabase. Refreshing the page starts a new shared-screen game.

## Set up online rooms with Supabase

The standalone game supports invite-only rooms for 4–8 players. GitHub Pages hosts the Vue app, Supabase handles guest sign-in and live updates, and the host's browser holds the match state. Keep the host tab open while playing.

1. Create a fresh [Supabase project](https://supabase.com/dashboard) with the Data API enabled. Use the Free plan if it meets your needs.
2. In **Authentication → Sign In / Providers**, enable **Allow new users to sign up** and **Allow anonymous sign-ins**, then save.
3. In **SQL Editor → New query**, run [setup.sql](supabase/setup.sql) once per fresh project, then run the [party rooms migration](supabase/migrations/20261215000000_codenames_party_rooms.sql) and the [two-player migration](supabase/migrations/20261215000001_codenames_two_player.sql) in order. For an existing room database, apply only the missing incremental migrations in order.
4. In **Realtime → Settings**, turn off **Allow public access to channels**. This is a project-wide setting.
5. Open **Connect** in the Supabase dashboard and copy the **Project URL** and **Publishable key** (`sb_publishable_…`). Keep the database password and any secret API keys out of the frontend and this repository.
6. In your GitHub fork, open **Settings → Secrets and variables → Actions → Variables**. Add two separate **repository variables** and enter only the raw value for each.
   - `VITE_SUPABASE_URL` with the Project URL.
   - `VITE_SUPABASE_PUBLISHABLE_KEY` with the publishable key.
7. In **Actions**, run **Deploy standalone game to GitHub Pages** on `main` to build with the new variables.

For local development, place the same two variables in `standalone/.env.local` before running `npm run dev:static`.

To verify the setup, open the game and choose **Connect as guest → Create Room**. Open the invite in three other browser profiles so each guest gets a separate identity. Fill all four required roles, start the match, and check that a clue and guess update every board while only spymasters see unrevealed card identities.
