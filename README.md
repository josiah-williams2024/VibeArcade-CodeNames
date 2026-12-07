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

The game is pass-and-play on one shared device. Refreshing the page starts a new game.
