# Signing a release candidate

`Sign release candidate` builds one approved commit, signs it with the production
key and hands back an encrypted file. It creates no tag or release and uploads
nothing to Google Play. `release.yml` is separate and still publishes when a tag
is pushed.

This repository is public, and so are its workflow artifacts. The signed APK, AAB
and debug symbols are therefore encrypted to a key that only the owner holds.
GitHub has just the public half, which can lock the file but not open it.

## Set up once

1. On your own computer, in Git Bash, create the key and choose a strong passphrase:

   ```
   gpg --quick-generate-key "Cliply release candidates" default default 2y
   gpg --armor --export "Cliply release candidates"
   ```

   Back up the private key and its passphrase somewhere safe. Never put them on GitHub.
2. On GitHub, open Settings > Environments and create `release-signing`:
   - **Required reviewers:** the people who may approve signing. If you start and
     approve runs yourself, leave "Prevent self-review" off.
   - **Deployment branches and tags:** "Selected branches and tags", with only the
     branch `main`.
   - **Environment variables:** `RC_ENCRYPTION_PUBLIC_KEY`, holding the whole
     public key block from step 1.

The workflow stops if the reviewer, branch rule or key is missing. It uses the
repository secrets that `release.yml` already uses: `ANDROID_KEYSTORE_BASE64`,
`KEYSTORE_PASSWORD`, `KEY_ALIAS` and `KEY_PASSWORD`.

## Sign

1. Push the commit to `main` or a `development/` branch. Pushing makes its source public.
2. Go to Actions > Sign release candidate > Run workflow. Keep `main` selected and
   enter the full 40-character commit.
3. When the checks pass, compare the version and commit in the run summary, then approve.
4. Within 7 days, download `encrypted-release-candidate` and unzip it. In Git Bash:

   ```
   sha256sum Cliply-*.tar.gpg          # must match the run summary
   mkdir candidate
   gpg --decrypt Cliply-*.tar.gpg | tar -x -C candidate
   cd candidate && sha256sum -c SHA256SUMS.txt
   ```

Keep `debug-symbols` for every version you publish; crash reports can't be read
without them. Then delete the artifact from the run page.

## On your own computer instead

This is how 1.3.0 was signed. Nothing secret leaves the computer, and the scripts need no
change for a new version.

1. After approval to raise the version, change `version` in `pubspec.yaml` and commit it.
2. Build that commit, without any key:

   ```
   powershell -File tool\build-unsigned.ps1 -Commit <full commit>
   ```

   The files go to `cliply-releases\<version>\unsigned`, beside the repository. Test them.
3. To approve exactly those files, copy their `approved-release.json` to `tool\` and commit it.
4. Run `tool\sign-release.ps1 -CheckOnly`, then the same without `-CheckOnly`. It asks for the
   passwords, and signs only files that match the committed approval.

`build-unsigned.ps1 -Rehearsal 1.4.0+7 -OutputDir <folder>` tries the release build before the
version is approved. Such a build has no approval record, so it can't be signed by mistake.

## Limits

- The signing secrets belong to the whole repository, so anyone who can push a
  branch could write another workflow that uses them. Keep write access small.
- A signed build made later by `release.yml` has different checksums. Publish the
  exact file you tested.
