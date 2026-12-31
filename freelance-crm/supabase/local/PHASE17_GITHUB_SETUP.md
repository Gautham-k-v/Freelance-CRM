# Phase 17 GitHub App setup

Sanitized. Do not paste private keys, installation tokens, or webhook secrets into chat, tickets, screenshots, or Git.

The operator authorized creating and installing a dedicated read-only GitHub App on `Gautham-k-v/Freelance-CRM`. Do not create another GitHub repository. Use existing commits and pull requests. Do not modify repository contents solely to manufacture test activity.

## What the App is for

The CRM needs read-only access to repository metadata, commits, and pull requests for projects that an administrator connects. The App must not write to GitHub.

## Create the App

1. Open GitHub and sign in as the account or organization that will own the App.
2. Open Settings → Developer settings → GitHub Apps → New GitHub App.
3. Set GitHub App name to `Freelance CRM Integration`, or an available equivalent if that name is taken.
4. Set Homepage URL to `http://127.0.0.1:5173`.
5. Leave Callback URL empty. This phase does not use user OAuth login.
6. Leave Expire user authorization tokens unused.
7. Disable Webhook → Active for the first local implementation. Recovered requirements do not mandate webhook ingestion. Do not expose a public tunnel.
8. Repository permissions:
   - Metadata: Read-only
   - Contents: Read-only
   - Pull requests: Read-only
9. Leave all other repository, organization, and account permissions at No access.
10. Where can this GitHub App be installed: Only on this account.
11. Create the GitHub App.
12. On the App page, note the App ID. Do not copy the private key into chat.
13. Generate a private key. GitHub downloads a `.pem` file. Move that file to a protected local path outside the Git repository.
14. Do not commit the `.pem` file.

## Install the App

1. On the App page, choose Install App.
2. Install only on the account that owns the authorized test repository.
3. Choose Only select repositories.
4. Select only `Gautham-k-v/Freelance-CRM`. Do not select all repositories.
5. Do not modify repository contents solely to create test activity. Use existing commits and pull requests.
6. After installation, note the installation ID from the installation URL or App installation settings. The installation ID is not a secret, but it still belongs in server configuration rather than frontend code.

## Store local secrets

Add these keys only to `freelance-crm/supabase/functions/.env.local`:

```
GITHUB_APP_ID=
GITHUB_APP_INSTALLATION_ID=
GITHUB_APP_PRIVATE_KEY=
```

`GITHUB_APP_PRIVATE_KEY` may contain the PEM text with escaped newlines. Keep the file gitignored. Do not add these values to `.env`, `VITE_` variables, frontend storage, or database tables.

Restart local Edge Functions after saving the file.

## Hosted configuration later

Hosted acceptance is not part of this local setup. When later authorized, store the same three secrets in the hosted function environment. Do not place them in GitHub Pages build variables.

## After configuration

The App is installed on `Gautham-k-v/Freelance-CRM` only. Local credentials stay in the gitignored function environment file. Do not paste the private key or any token. Genuine local acceptance verified installation authentication, selected-repository restriction, commits, pull requests, synchronization, publication, and disconnection against that repository.
