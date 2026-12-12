# Working rules for Claude

## Never ask the user for secrets
- Never ask the user for an API key, token, password or other secret. That covers chat messages, credential forms (`request_credential`) and instructions to set one themselves.
- Use the access this session already has instead: the connected MCP connectors (Cloudflare, Supabase, GitHub via `gh`) and public or publishable keys fetched through them (for example `get_publishable_keys`).
- If a step really can't be done without a secret, do everything else. Then say in one line what is blocked. Do not ask for the secret.

## Deploy targets
- App: Cloudflare Workers via vinext, worker `marvz-studio-crm`, configured in `cloudflare.config.ts`. Build with `npm run build:vinext`.
- Database: Supabase project `squad-crm` (ref `uqxxzamsousoshuillmd`). Apply migrations with the Supabase MCP `apply_migration`.
- The build needs `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY`, in `.env.production.local` (gitignored). Both are public values: the URL and the publishable key.
- Live URL: https://marvz-studio-crm.marvinmcv.workers.dev
- Deploys run on Cloudflare Workers Builds, connected to this GitHub repo. Every push to `claude/intelligent-ptolemy-y7zmwf` builds and deploys automatically: build `npm run build:vinext`, deploy `npx cf deploy --force`, build trigger `64d58d8c-25e6-429a-8ad8-0297b6755bc6`. The Supabase URL and publishable key are set as build variables on that trigger. To deploy, push. Use the Cloudflare MCP to inspect builds and logs.
