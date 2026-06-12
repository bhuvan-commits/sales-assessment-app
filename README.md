# Sales Assessment App

Private sales hiring assessment app with candidate details, PIN access, timed sections, automatic scoring, and an admin dashboard.

## Local Start

```powershell
node server.js
```

Open:

```text
http://localhost:4173
```

## Admin

Default local password:

```text
Admin@12345
```

For hosted use, set `ADMIN_PASSWORD` in Render.

## Render Deployment

Use this app as a Node web service.

- Build command: leave blank
- Start command: `node server.js`
- Environment variable: `ADMIN_PASSWORD`

Render will provide a public HTTPS URL after deployment.

## Important Data Note

The current app stores PINs and candidate results in `data/db.json`. This works for a first test, but for serious public hiring it should be moved to an online database so results survive restarts and multiple deployments.
