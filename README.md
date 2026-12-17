This repository demonstrates a Fabric CI/CD scenario using [Fab Inspector](https://github.com/NatVanG/fab-inspector) to run rules-based validation against Fabric items under source control.

## Repository Layout

- `src/`: Fabric artifacts to validate (reports, semantic model, notebook, pipeline).
- `fab-inspector-rules/`: Rule sets used by Fab Inspector.
- `.github/workflows/`: GitHub Actions workflow examples.

## GitHub Workflow Examples

This repo includes eight manual (`workflow_dispatch`) examples under [`.github/workflows/`](.github/workflows/):

| Workflow file | Authentication | Configuration | Results |
|---|---|---|---|
| `fab-inspector-docker.yml` | None | None | GitHub annotations |
| `fab-inspector-cli-download.yml` | None | None | GitHub annotations |
| `fab-inspector-docker-oidc.yml` | **OIDC federation (preferred)** | Shared `fabric` environment variables below; no credential secret | GitHub annotations + OneLake JSON |
| `fab-inspector-cli-download-oidc.yml` | **OIDC federation (preferred)** | Same as Docker OIDC | GitHub annotations + OneLake JSON |
| `fab-inspector-docker-certificate.yml` | Service principal certificate | Shared variables + certificate secrets below | GitHub annotations + OneLake JSON |
| `fab-inspector-cli-download-certificate.yml` | Service principal certificate | Same as Docker certificate | GitHub annotations + OneLake JSON |
| `fab-inspector-docker-clientsecret.yml` | Service principal client secret (legacy example) | Repository secrets `FABRIC_CLIENT_ID`, `FABRIC_TENANT_ID`, `FABRIC_CLIENT_SECRET`; variable `ONELAKE_OUTPUT_FOLDER` | GitHub annotations + OneLake JSON |
| `fab-inspector-cli-download-clientsecret.yml` | Service principal client secret (legacy example) | Same as Docker client secret | GitHub annotations + OneLake JSON |

All examples inspect **local artifacts in `src`**, using `fab-inspector-catalogs/sample-catalog.json`. The catalog references public rules. Authentication in the authenticated examples is used to write results to OneLake; these workflows do not inspect or deploy a live Fabric workspace.

Docker examples run on Ubuntu. All CLI examples offer Ubuntu, Windows, and macOS runner selection and reuse the download actions under `.github/actions/`.

## Recommended Authentication Approach

For **GitHub-hosted Actions accessing Microsoft Fabric**, prefer these approaches in order:

1. **OIDC workload identity federation.** A dedicated Microsoft Entra application/service principal trusts the approved GitHub repository/environment identity. GitHub issues a short-lived assertion that Entra exchanges for resource access tokens; there is no long-lived credential secret to store or rotate in GitHub.
2. **Certificate-based service principal authentication**, when federation is unavailable. Register the public certificate in Entra and protect the private-key-bearing PFX and password as environment secrets. Plan certificate expiry monitoring, rotation, and revocation.
3. **Client secret**, only when the above are unavailable. Use protected secrets, short credential lifetimes, and rotation. Existing examples are retained for compatibility, not as the recommended starting point.

For purely local validation with no OneLake access, use an unauthenticated workflow instead. Managed identity can be appropriate for a dedicated Azure-hosted runner, but that is a different hosting scenario, not an additional example here. Do not expose an identity-enabled runner to untrusted PR jobs.

### Two ways to integrate OIDC with Fab Inspector

| Integration | Use case and considerations |
|---|---|
| `azure/login` with OIDC, then `-authmethod azurecli` | Conventional runner-installed CLI integration. For Fabric-only access, Azure Login supports `allow-no-subscriptions: true`; no Azure subscription role is required. The Azure CLI session is on the host, not automatically available inside Docker. |
| Native `-authmethod federatedtoken` | Used by both OIDC examples here. Works directly with the assertion and avoids sharing an Azure CLI credential cache with a container. No Azure Login step or subscription ID is required. |

Neither integration is inherently a stronger authentication method: both use Entra federation. This template chooses native federation for consistency across CLI and Docker. It requests the assertion **after** downloads/image pulls and immediately before inspection. The fixed assertion cannot renew after expiry; an already issued access token has its own lifetime, but later token exchanges can fail. Long-running jobs need an authentication integration capable of obtaining fresh assertions, or must be split into bounded runs; Azure Login alone is not a guarantee of indefinite renewal.

The GitHub assertion's audience is `api://AzureADTokenExchange`. It is **not** a Fabric or OneLake access token. Fab Inspector exchanges it for the resource-specific access tokens it needs; OneLake uses the Storage audience. `ACTIONS_ID_TOKEN_REQUEST_TOKEN` only authorizes requesting the assertion and must not be passed as `FABRIC_FEDERATED_TOKEN`.

## Recommended Setup

The following steps configure either new OIDC workflow. Use the certificate alternative below only if federation is unavailable.

### 1. Create a dedicated Entra identity

Register a single-tenant application in **Microsoft Entra ID > App registrations** and ensure its service principal exists in the Fabric tenant. Record the **Application (client) ID** and **Directory (tenant) ID**. Use separate identities for production and non-production trust boundaries rather than a broadly privileged shared identity.

Authentication proves this identity; it does **not** grant Fabric permissions. Do not grant Azure subscription Contributor or Fabric workspace Admin just to make authentication work.

### 2. Create and protect the GitHub environment

In the repository created from this template, open **Settings > Environments** and create **`fabric`**. This is a GitHub deployment environment, not a Fabric workspace or Fabric Environment item.

Configure deployment branch/tag rules to permit only trusted branches, and required reviewers where supported by your GitHub plan and repository visibility. Protect those branches and changes to workflow files, local actions, rules, and inspection inputs. A manual trigger alone is not an authorization boundary.

The new jobs declare `environment: fabric`, but YAML does **not** create approval or branch protection rules. Configure and verify protections before adding credentials or federation trust. Because these jobs use an environment-bound OIDC subject, branch restrictions must be enforced by the environment; the default subject does not also bind a branch.

### 3. Add narrowly scoped OIDC federation trust

In the Entra application's **Certificates & secrets > Federated credentials**, add a credential matching:

| Field | Value |
|---|---|
| Issuer | `https://token.actions.githubusercontent.com` |
| Audience | `api://AzureADTokenExchange` |
| Subject | The **exact** subject for your repository and `fabric` environment |

For repositories using the legacy default subject, the subject is:

```text
repo:OWNER/REPOSITORY:environment:fabric
```

GitHub documents an immutable default subject for newer repositories (and repositories moved to that format), including repositories created from templates. In that case the subject is:

```text
repo:OWNER@OWNER_ID/REPOSITORY@REPOSITORY_ID:environment:fabric
```

Use your repository's actual OIDC configuration and [GitHub's subject reference](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims), especially if your organization customizes subjects. Numeric repository/owner IDs can be found with `gh api repos/OWNER/REPOSITORY --jq '{owner_id: .owner.id, repository_id: .id}'`. Do not assume that a portal wizard generates the right subject for every repository. Use a custom issuer/subject entry if necessary.

Do not copy this template repository's identity into your trust policy, trust an entire organization, or add a wildcard/pull-request trust to bypass a mismatch. Repository/environment trust covers any eligible workflow in that repository using that environment, so protect workflow changes as well as environment access.

### 4. Authorize the service principal in Fabric and OneLake

Have the appropriate administrators:

- Add the service principal to a dedicated security group. Enable applicable Fabric tenant settings, including **Service principals can use Fabric APIs** when Fabric APIs are used, for that group rather than the whole tenant. Check the tenant's **Users can access data stored in OneLake with apps external to Fabric** setting for access from GitHub-hosted code.
- Grant only the target workspace/item access and OneLake **write** permissions needed for the output lakehouse. Read-only access is insufficient to upload JSON. Prefer an item-level Write grant where the item supports it; if a workspace role is required, Contributor can write but also grants broader access across that workspace. Do not default to Member/Admin. Use a dedicated output workspace/lakehouse when necessary to bound that access.
- Confirm that the target item, API, tenant policies, and network configuration support service principal access from the runner. Not every Fabric API/item supports service principals. A GitHub-hosted runner cannot reach a private-only endpoint without appropriate connectivity.

GitHub's `id-token: write` permission only allows requesting an OIDC assertion; it grants no Fabric data access. Entra token issuance and the `.default` scope likewise do not grant workspace, item, SQL, or OneLake permissions. No subscription ID or Azure subscription role is required for these native federation examples.

### 5. Add environment configuration

Under **Settings > Environments > fabric**, configure:

| Type | Name | Value |
|---|---|---|
| Variable | `FABRIC_CLIENT_ID` | Entra application (client) ID |
| Variable | `FABRIC_TENANT_ID` | Entra directory (tenant) ID |
| Variable | `ONELAKE_OUTPUT_FOLDER` | OneLake HTTPS folder URL, as below |
| Secret (certificate workflows only) | `FABRIC_CERTIFICATE_BASE64` | Base64-encoded password-protected PFX containing the private key |
| Secret (certificate workflows only) | `FABRIC_CERTIFICATE_PASSWORD` | PFX export password |

The IDs are configuration, not authenticators; these examples store them as variables. Follow your organization's classification policy. OIDC needs **no** client secret, certificate, or stored federated token.

For example, use the stable workspace and lakehouse GUIDs:

```text
https://onelake.dfs.fabric.microsoft.com/<workspace-guid>/<lakehouse-guid>/Files/fab-inspector-results
```

Alternatively, use `<workspace-name>/<lakehouse-name>.lakehouse/Files/fab-inspector-results`. The examples validate a folder under `Files` on the global OneLake HTTPS endpoint. They do not accept local output paths, regional endpoints, or private-link endpoints without adapting the validation and confirming Fab Inspector support.

### 6. Run and verify

Push the workflow files to the default branch. In **Actions**, select **fab-inspector-cli-oidc** or **fab-inspector-docker-oidc**, then **Run workflow** from a permitted branch. Approve the environment deployment if required. For CLI, select the runner and a compatible release.

Review the inspection annotations/logs and verify that JSON results appear in the configured OneLake folder. A rules-validation failure and an authentication/authorization failure are different issues; inspect the reported error rather than suppressing the exit code.

## Certificate Alternative

Use the same Entra identity, GitHub environment protections, Fabric authorization, and variables above, but register a certificate instead of an OIDC federated credential. The certificate jobs do not request `id-token: write`.

Register **only the public certificate** on the Entra application. Obtain an organization-approved, password-protected PFX containing its matching private key, and keep it outside the repository. Neither the PFX, private key, nor password belongs in source control or workflow artifacts.

From a trusted local machine with Node.js and GitHub CLI, encode and upload the PFX directly to the environment secret without printing its contents:

```bash
set -o pipefail
node -e "process.stdout.write(require('node:fs').readFileSync(process.argv[1]).toString('base64'))" \
  /secure/path/client.pfx |
  gh secret set FABRIC_CERTIFICATE_BASE64 --env fabric
gh secret set FABRIC_CERTIFICATE_PASSWORD --env fabric
```

Run this in your repository checkout (or pass the target repository to `gh`). The second command prompts for the PFX password. **Base64 is encoding, not encryption.** GitHub secrets have a 48 KB size limit, including the base64 expansion; do not split a large credential across logs or artifacts to work around that limit. Use a small PFX with only the required key/certificate material or a separately designed secure-store integration.

Run **fab-inspector-cli-certificate** or **fab-inspector-docker-certificate**. The workflows decode the PFX under `RUNNER_TEMP` immediately before inspection, restrict Unix permissions or Windows ACLs, pass its password only through the inspection step's environment, and delete the temporary certificate with an `always()` cleanup step. Docker mounts the certificate read-only and runs as the runner's UID/GID so the key need not be world-readable. Cleanup cannot be guaranteed after forced runner termination; use ephemeral, isolated runners and do not treat cleanup as secure erasure.

Monitor expiry and rotate before expiration: register the new public certificate, replace the environment's PFX/password, verify a run, then remove the old certificate from Entra. If compromised, revoke the registered credential immediately, replace it, and investigate access; removing a credential does not instantly invalidate access tokens already issued.

## Versions and Workflow Hardening

The new examples target **Fab Inspector `v4.2.0`**, whose released argument parser supports `federatedtoken`, `certificate`, and the credential environment variables used here. CLI defaults to that release; older releases are not assumed compatible. CLI also accepts `latest`, but an explicit compatible tag is preferable for repeatability.

The new Docker examples select `ghcr.io/natvang/fab-inspector:v4.2.0`. Confirm that tag is published in your environment before use; for stronger artifact integrity, resolve and pin its reviewed image digest. Existing Docker examples continue to use `latest`; existing CLI defaults are unchanged.

New workflows pin remote actions to full commit SHAs, disable persisted checkout credentials, grant only `contents: read` plus job-scoped OIDC permission where needed, and keep certificate/password/token data out of command-line arguments. Masked assertions are passed only to the inspection step; containers receive credentials by environment-variable name. Environment variables and masking are not a vault: do not run untrusted code in these jobs or enable shell tracing.

Keep pins updated through reviewed dependency updates, including security fixes. Review Fab Inspector CLI/image upgrades too; pinning an old release indefinitely is not a security strategy. For production, also pin/review the remote rules referenced by the sample catalog rather than relying on a moving `main` branch.

The original client-secret workflows are unchanged and do not use the protected `fabric` environment. To run them, configure the repository-level secrets/variable listed in the matrix; treat them as legacy examples, not hardened alternatives to the new workflows.

## Troubleshooting

| Symptom | Check |
|---|---|
| Configuration validation fails | Define the three variables on the exact `fabric` environment; use a OneLake lakehouse `Files` folder URL, not a local path. |
| Environment deployment is blocked | Check branch/tag rules, required reviewers, and availability of environment protections for your GitHub plan. |
| No matching federated identity / `AADSTS700213` | Compare the exact issuer, audience, and subject against the repository's OIDC configuration, including immutable IDs and the environment name. Do not print the assertion to debug it. |
| Token exchange fails late in a run | The fixed assertion may have expired. Request it immediately before work and use bounded runs or a renewable integration. |
| Certificate staging or loading fails | Check both certificate secrets, canonical base64 encoding, the PFX password, private-key presence, validity dates, and matching public certificate registration. |
| OneLake returns 401/403 | Check the correct tenant/identity, credential validity, applicable tenant settings, item write permission, and network policies. A successful token exchange does not prove authorization. |
| Image pull or older CLI fails | Verify the selected image tag exists and use a release supporting the documented flags/environment fallbacks. |

## Customizing For Your Project

- Change `-fabricitem` to target the folder that contains your Fabric item definitions.
- Point `-rules` to your own rule JSON file.
- Keep `-formats GitHub` when running in Actions so failures are visible in the run output.
- If you need to run automatically on commits/PRs, add triggers such as:
	- `push`
	- `pull_request`
  Keep untrusted PR validation unauthenticated and separate from credentialed jobs. Do not expose the protected environment or identity to untrusted PR code, including through `pull_request_target`.

## References

- [Fab Inspector CLI authentication reference](https://github.com/NatVanG/fab-inspector/blob/main/docs/cli-reference.md)
- [GitHub OIDC with Azure](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-azure)
- [Azure Login OIDC and subscription-free login](https://github.com/Azure/login)
- [Fabric API identity support](https://learn.microsoft.com/en-us/rest/api/fabric/articles/identity-support)
- [OneLake API access and token audience](https://learn.microsoft.com/en-us/fabric/onelake/onelake-access-api)
- [OneLake security and permissions](https://learn.microsoft.com/en-us/fabric/onelake/security/get-started-security)
