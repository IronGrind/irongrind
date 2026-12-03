# Iron Grind Gym Management Portal

Iron Grind is a web-based gym management portal developed for the capstone study. This repository contains the application, shared assets, and Supabase backend files.

## Project map

| Location | Contents |
| --- | --- |
| `index.html`, `admin.html`, `staff.html`, `customer.html`, `register.html`, `reset-password.html`, `attendance-phone.html` | Portal pages and workflows |
| `assets/` | Shared styles, scripts, and images |
| `supabase/functions/` | Supabase Edge Functions |
| `supabase/migrations/` | Versioned database schema changes |

Study and defense deliverables are kept locally in `Documentations/` and are intentionally excluded from this GitHub repository. They are not runtime dependencies of the application.

## Run the portal locally

Requirements: Node.js 20 or later.

```powershell
npm install
npm start
```

Open <http://127.0.0.1:4173>. The local server serves the project files; Supabase services and deployment are managed separately.
### Fresh V2 Supabase project

Use the V2 workspace for CLI operations. The fresh hosted database has project ref wylnofhmnhjswdkumgny. Verify the linked project before running npx.cmd supabase db push --linked --dry-run. The active baseline is supabase/migrations/20261202000002_create_v2_baseline.sql. The previous migration chain is preserved in supabase/migrations_archive/v1-compatible. The baseline has been deployed and verified in the fresh V2 project. The local V2 browser client uses the same project and its publishable key. Account provisioning and V2 login, dashboard, and scanner integration are pending.


### First V2 administrator

Create the administrator in the V2 Supabase Authentication Users dashboard and link its Auth ID to an active admin row in authorized_accounts. Use the assigned username in the Admin / Staff login and enroll a TOTP authenticator when prompted. The database grants inventory read access only after MFA.
