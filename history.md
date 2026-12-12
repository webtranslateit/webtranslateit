## Version 4.0.0 / 2026-12-12

**`wti` now talks to API v2 when you use an API token (`wti_…`).** With a legacy project API key it keeps using API v1, as before.

### Are you affected?

| You use | What happens when you upgrade |
| --- | --- |
| A legacy project API key | `wti` stays on API v1 and works as before, apart from the changes under "For everyone". |
| An API token (`wti_…`) | `wti` moves to API v2. Read "With an API token", above all if you run `wti push` in CI. |
| Ruby 3.0, 3.1 or 3.2 | `wti` 4 does not install. Upgrade Ruby, or stay on `wti` 3.5. |

To keep an API token on API v1, set the environment variable `WTI_API_VERSION=1`, or add `api_version: 1` to `.wti`. The environment variable wins.

### Why two APIs, and for how long

API v2 tells you what happened: a push knows whether its import worked, errors have a clear reason, and an archive of thousands of files is built in the background. It only accepts API tokens, and many projects still use a legacy key, so `wti` speaks both.

* **All of `wti` 4.x supports API v1 and API v2.** You can upgrade now and move to an API token later. To move, create a token in Project settings → API, and put it where your legacy key was.
* **A later major version (5.0 at the earliest) may drop API v1 from `wti`.** It will not do so before API v2 covers everything `wti` does, `push --label` included, and before `wti` has warned users of legacy keys for at least 12 months.
* **API v1 itself is not going away.** Older versions of `wti` and your own scripts keep working.

### For everyone

* **Ruby 3.3 or newer is required** (was 3.0). Ruby 3.0 to 3.2 are end of life.
* **New dependency: the `webtranslateit-sdk` gem**, which talks to API v2.
* **`wti mv` stops and exits `1` when the file could not be renamed.** It used to go on, and delete the local translation files.
* `wti addlocale` and `wti rmlocale` print one line when the locale cannot be added or removed, instead of a backtrace. They still exit `1`.
* `--debug` hides the `Authorization` header and the API key.
* `wti diff` says why the remote file could not be fetched.
* A rejected credential in the threads of `wti pull` prints one line, without backtraces.

### With an API token

**`wti push` waits for the import, and fails when the import fails.** Before, it stopped as soon as the upload was accepted, so a file with a syntax error looked like a success.

* All the files of a locale are uploaded first, then `wti` waits for their imports together. One request checks up to 500 imports.
* Each file gets its line as soon as its import ends:

| Line | Meaning | Exit code |
| --- | --- | --- |
| `OK (3 segments added, 2 updated)` | Imported. | `0` |
| `Skipped` | The file is already up to date. | `0` |
| `Import failed` | The reasons follow, with the line number when there is one. | `1` |
| `outcome unknown (import N still running)` | The import is slow: `wti` stopped waiting, the import goes on. | `0` |
| `outcome unknown (import N): ...` | The server could not be asked what became of the import. The reason follows. | `1` |
| `not pushed: another import is still running, try again` | Another import of the same file did not end within 5 minutes. | `1` |

* `wti` waits at least 5 minutes for the imports of a locale. Beyond 300 files it waits one more second per file, up to 30 minutes.
* `wti push --no-wait` returns once the imports are queued, as before.

**`wti pull` downloads what changed, and `wti pull --zip` is for large pulls.**

* Without `--zip`, files that are up to date are skipped and the others take one request each. The API allows 600 requests a minute, so thousands of files take many minutes. This happens when nothing is there yet, as on a fresh CI checkout.
* With `--zip`, WebTranslateIt builds one zip of all the locales you need in the background. `wti` waits for it, downloads it and writes the files that changed. Use it in CI when the project has hundreds of files or more.
* The zip holds every file of those locales, even if few changed. When you have most files already, a pull without `--zip` is quicker.
* `wti` waits up to 30 minutes for the zip, and prints its progress every 30 seconds. It keeps the zip in memory while it unpacks it. `--threads` only matters for the files downloaded one by one.
* A file that cannot go in the zip, because it is being imported for instance, is downloaded on its own. When no zip can be had at all, `wti` says why and downloads the files one by one.
* With a legacy key `--zip` still uses API v1: one request per locale, or a single one for the whole project.
* Files are compared by their MD5 checksum instead of SHA-1, and are written atomically.

**Other commands:**

* **`wti mv` renames the file without uploading its content**, then pulls the files under their new names.
* **`wti mv` and `wti rm` take source files only.** On a translation they name its source file and exit `1`.
* **`wti push` skips translations of Markdown, HTML and plain text files**, which cannot be uploaded, instead of failing.
* **`wti push --label` still goes through API v1**, with the same token.
* **`wti status`** reads its counts from API v2. Its exit codes follow the same rule: `100` when a language is not completely translated, `101` when it is not completely proofread.
* **An organization token needs `project_id`** in `.wti`, or `WTI_PROJECT_ID`. Without it, `wti` lists the projects it can reach. `wti init` writes it for you.
* **A project that does not accept API tokens yet** stops `wti` with a message: let a manager enable them in Project settings → API, or use the legacy key.
* A file that cannot be read or written is reported on its line, and the others carry on.
* `wti` says what it is waiting for when a wait is over 2 seconds: the rate limit, a busy server, or a file that is being imported. `wti mv` and `wti rmlocale` retry when a file is locked.

### If you use `wti` as a Ruby library

* `Commands::Base#with_connection` yields a `Backend` rather than a connection. `file.fetch`, `file.upload`, `file.create` and `file.delete` still take a v1 connection.
* `TranslationFile#upload` ignores `rename_others:` and `destination_path:` on API v2. Use `TranslationFile#rename`.
* `Configuration#files` reads the files of every locale with an API token. `files_for(locale:)` reads one locale only.
* `AutoFetch` no longer raises on a locale the project does not have, and reads the project once every five minutes with an API token.
* `String`, `Term` and `Translation` still use API v1.

## Version 3.5.0 / 2026-11-05

* Support the new API tokens (project, personal, integration) besides the project API keys. The environment variable `WTI_PROJECT_API_KEY` and the `api_key` setting in `.wti` keep their names.
* Support organization tokens: set `project_id` in `.wti`, or `WTI_PROJECT_ID`, to the project's numeric id and `wti` addresses `/api/projects/<id>` instead of `/api/projects/current`. A non-numeric id is rejected. When the API finds no project for a `wti_` token at `/api/projects/current`, `wti` prints a hint, once. `wti init` writes `project_id` into `.wti` when `WTI_PROJECT_ID` is set.
* Friendlier errors: a project accepting API tokens only (`legacy_token_disabled`), a revoked or expired token (`invalid_token`) and a read-only token used for writing (`insufficient_scope`) now say what to do.
* User-facing text says "API token" rather than "Project API Key".

## Version 3.4.0 / 2026-11-04

* **The project API key is now sent in an `Authorization: Bearer` header instead of in the URL.** Requests go to `/api/projects/current/...` rather than `/api/projects/<api key>/...`, so the key no longer ends up in proxy, load balancer and server logs. webtranslateit.com accepts the header since 2026-11-04. Earlier `wti` versions keep working: the API still accepts the key in the URL.
* Caution: `wti --debug` prints the raw HTTP exchange through Net::HTTP, which now includes the `Authorization` header and therefore your API key. Don't paste debug output into tickets or CI logs.
* `wti init` keeps the API token out of `.wti` when `WTI_PROJECT_API_KEY` is set: the generated file reads `api_key: <%= ENV['WTI_PROJECT_API_KEY'] %>`, so it can be committed safely. Without parameters, `wti init` uses the token from the environment instead of prompting for it. Otherwise `wti init` still writes the token, and now warns when `.wti` is inside a git repository and not ignored. It also warns when `WTI_PROJECT_API_KEY` is set to a different token than the one passed, since the environment takes precedence.
* Document `WTI_PROJECT_API_KEY` and ERB in `.wti` in the readme.

## Version 3.3.0 / 2026-09-17

* Add `--zip` option to `wti pull`. It downloads the language files through the zip file endpoint: one request per locale instead of one request per file, and a single request when the whole project is pulled. Much faster on projects with many files, for instance when pulling translations in a build. Files already up to date are left alone, only the locales needing an update are requested, and an archive which fails to download fails its own files instead of aborting the pull. #473
* **`wti pull` now reports download and write failures in its exit code.** `Commands::Base#with_connection` returned the connection rather than the block's value, so `pull` discarded its per-file results and always exited `0`. Builds which were silently green on a partially failed pull will start failing.
* Support json 3. `multi_json` 1.19 passes parse options positionally, which json 3 rejects, so API error messages came back as raw JSON. Replace `multi_json` with the `json` gem, which ships with Ruby, and run CI against both json 2 and json 3.

## Version 3.2.3 / 2026-04-09

* Handle HTTP 429 (rate limit) errors: add `RateLimitError` class, retry with backoff respecting the `Retry-After` header, and fix garbled error messages when the response body is not JSON.
* Add `--threads N` option to `wti pull` to control the number of concurrent download threads. Defaults to 10. Use `--threads 1` for sequential pulls.
* Modernize code for Ruby 3.0+: use `match?` instead of `!~`, `start_with?`/`delete_prefix` instead of index slicing, array difference instead of `reject`, and remove redundant `|| nil` fallbacks.

## Version 3.2.2 / 2026-03-03

* Replace O(n²) string concatenation loop in `StringUtil#backward_truncate` with `String#ljust`.
* Move `$stdout.sync = true` and parameter validation into `Base`. Add `Base#require_parameters!` helper, replacing 5 duplicate `validate_parameters!` methods. Drop `Metrics/MethodLength` `rubocop:todo` from Pull.
* Refactor all command classes for consistency: extract small private methods, use guard clauses, and drop all `rubocop:todo` annotations for `Metrics/AbcSize`, `Metrics/MethodLength`, `Metrics/CyclomaticComplexity`, and `Metrics/PerceivedComplexity` across Add, Addlocale, Diff, Init, Match, Mv, Rm, Rmlocale, and Status. Add `Configuration#target_files_for` to centralize `master_id` lookups.
* Ensure `Addlocale#call` and `Rmlocale#call` return `true` on success. Previously they returned `nil`, causing `Runner` to `exit 1` even after successful operations.
* Remove dead code: commented-out `ignore_files` method in `Configuration`, unused `last_modification` in `TranslationFile`, unused `titleize` in `StringUtil`.
* Replace `Object#in?` (ActiveSupport) with `Array#include?` in `fetch_translations`. #435
* `Configuration#initialize` now defaults to `Dir.pwd` instead of `Rails.root`, removing the hard Rails dependency. #435
* Add `Configuration#files_for` to centralize locale and path filtering. Replaces duplicated `find_all`/`sort` logic in Pull, Push, Diff, and Match commands. #436
* Split `Util` class into focused modules: `HttpResponse`, `Concurrency`, and `Prompt`. `Util` retains only `version`, `calculate_percentage`, and `can_display_colors?`. #434
* Extract `Configuration#load_project_data` to eliminate duplicated logic between `initialize` and `reload`. #433
* Refactor `Util.handle_response` to return response body consistently and let callers decide what to print. Extract `status_label` for display formatting. #423
* Remove `Hash#stringify_keys!` monkey-patch in favour of `Hash#transform_keys(&:to_s)`. #432
* Extract `Spinner` class from `Runner#throb`. Thread management, ANSI codes, and frame animation are now testable and reusable. #426
* Add `Connection#get`, `#post`, `#put`, `#delete` wrappers to eliminate repeated `Net::HTTP::*.new` / `Util.add_fields` / `http_connection.request` boilerplate across all API call sites. #424
* Simplify `fetch_locales` in `Pull` and `Push` commands. Extract `warn_unknown_locales` helper. Remove deprecated `--all` and `--low-priority` options from `push` and `add` commands. #422
* Extract `TranslationBase` base class from `Translation` and `TermTranslation` to share `initialize`, `save`, `to_json`, and API path logic. #425
* `Util.with_retries` now re-raises `Timeout::Error` after exhausting retries instead of returning `false`. Methods like `find_all`, `find`, `create`, and `update` now return consistent types. #411
* Standardize `to_hash`/`to_json` pattern across all model classes. Make `to_hash` private in `ApiResource`, `String`, and `Term`. Convert positional boolean to keyword argument. #410
* Extract threading logic into `Util.concurrent_batch`. Simplify `Pull#pull_files` and fix thread-safety bug with shared mutable state. Use `Thread#value` for error propagation. #409
* Separate display logic from business methods in `TranslationFile`. `fetch`, `upload`, `create`, and `delete` now return a `Result` struct instead of printing to stdout, enabling programmatic use without terminal side-effects. Remove broken `modified_remotely?` dead code. #407
* Refactor long parameter lists to use keyword arguments in `TranslationFile#upload` and `TranslationFile#initialize`. Extract `TranslationFile.from_api` factory method. Remove unused `_global_options` parameter from `Runner#initialize`. #405
* Replace fragile path splitting with `File.dirname` in `TranslationFile#fetch`. Add specs. #408
* Decompose `CommandLine` god class into 11 focused command classes under `Commands::` namespace, rename to `Runner`. #404
* Extract `ApiResource` base class from `String` and `Term` to remove duplicated CRUD logic. #403
* Fix generic `rescue` blocks to capture and re-raise `StandardError`. #406
* Extract `Util.with_retries` helper to deduplicate retry logic. #402

## Version 3.2.1 / 2026-03-02

* Refactor `Connection` class to eliminate class variables. #254
* Fix `find_all` to guard against non-2xx API responses. #355

## Version 3.2.0 / 2026-01-14

* Add `wti diff` command.

## Version 3.1.2 / 2025-06-06

* Fix `wti mv` command. #366

## Version 3.1.1 / 2024-10-07

* Remove unused rake generators. Use `wti init` command instead.

## Version 3.1.0 / 2024-09-19

* Remove support for ruby 2.7. Minimum supported ruby version is 3.0. #328
* Dependency updates.

## Version 3.0.2 / 2024-01-08

* Fix: Limit the amount of threads used. #294

## Version 3.0.1 / 2023-11-30

Fix frozen string literal bug happening when pulling long files names needing truncation. #288

## Version 3.0.0 / 2023-09-20

* Remove dependency on `multipart_post`. #255
* Add frozen string litteral comments. #251
* Bump minimum ruby version to ruby 2.7.
* Don’t rescue SSL errors. #257

## Version 2.8.3 / 2023-04-19

* Fix `wti addlocale` and `wti rmlocale` commands. #253

## Version 2.8.2 / 2023-04-18

* Fix crash caused by use of API from older Multipart versions. #246 (@rogerluan)
* Relax dependency to `multipart_post` to `>=0`.

## Version 2.8.1 / 2023-03-13

* Replace YAML API calls with JSON API calls. (#242)

## Version 2.7.6 / 2023-01-02

* Add ruby 3.2 to CI matrix.
* Dependencies upgrade and code refactoring.

## Version 2.7.5 / 2022-11-17

* wti now works with `multipart_post = 2.0.0` AND `multipart_post >= 2.2.0`.

## Version 2.7.4 / 2022-11-01

* Remove `low-priority` argument as in `wti push --low-priority` and `wti add --low-priority`. All the file imports in WebTranslateIt.com are now top priority.

## Version 2.7.3 / 2022-10-28

* Relax dependency on `multipart_post`. Also made sure that wti works with `multipart_post >= 2.0.0 and < 2.3`.

## Version 2.7.2 / 2022-10-14

* Specify a minimum version for dependency `multipart_post`.

## Version 2.7.1 / 2022-10-14

* Potential fix potential for issue `uninitialized constant WebTranslateIt::TranslationFile::Multipart`.
* Code refactoring.

## Version 2.7.0 / 2022-10-10

* New: Ability to see translation statistics per file.
  - `wti status` gives the whole translation project statistics.
  - `wti status path/to/file` gives the file translation statistics.
* Update readme file (installation instructions and add link to Docker package).
* Fix Rspec ExampleWording offences.

## Version 2.6.4 / 2022-09-22

* Move development dependencies to Gemfile and commit Gemfile.lock to version control.
* wti now sends a `User-Agent` header.

## Version 2.6.3 / 2022-06-14

* Fix deprecation warning. #181
* Set minimum ruby version to 2.6. It is [EOL since December 2018](https://endoflife.date/ruby), but it’s still the default ruby shipped with Mac OS Monterey.

## Version 2.6.2 / 2022-04-05

* Fix `wti init` command with ruby 3.1. #177

## Version 2.6.1 / 2022-03-09

* Display error message for `before_pull`, `after_pull`, `before_push`, `after_push` hooks.
* Remove `silence_errors` option in configuration file. If SSL isn’t properly configured, it needs to be fixed by updating your cert chain.

## Version 2.6.0 / 2022-03-08

* Code cleaning using Rubocop.
* Add ability to ignore files from pulls with a setting in the `.wti` file. Example:
  `ignore_files: ['**/fr.yml', 'config/locales/js/*.yml', 'config/locales/app/fr.yml']`

## Version 2.5.4 / 2022-03-08

* Better support for `before_pull`, `after_pull`, `before_push`, `after_push` hooks. They now display the command output, and write an error message if the exit status of the command was not successful.

## Version 2.5.3 / 2022-02-04

* Properly fix ruby compatibility issues.

## Version 2.5.2 / 2022-02-02

* Fix compatibility issues with rubies < 2.6.

## Version 2.5.1 / 2021-11-15

* Ruby 3.1.0 compatible.

## Version 2.5.0 / 2021-11-15

* Display files that are being updated on WebTranslateIt but are not ready to be downloaded by a `*`.

``` bash
~/Desktop/test% wti pull
# Pulling files on test 3
*cs-CZ.de.yml                                       | 65a7fc8..65a7fc8  Skipped
 en.yml                                             | ffd8096..ffd8096  Skipped
 i18nextv4.de.json                                  | 142aca7..142aca7  Skipped
*cs-CZ.yml                                          | 42c32a3..42c32a3  Skipped
 de.yml                                             | 9dda491..9dda491  Skipped
 test.de.json                                       | 48a9c13..48a9c13  Skipped
 test.de.txt                                        | 8f305f3..8f305f3  Skipped
 test.json                                          | 7a9478f..7a9478f  Skipped
 i18nextv4.json                                     | 84d6cdf..8776cb3  OK
 test.txt                                           | 8f305f3..7a1a5db  OK
```
* Improve help on `wti status` documentation.

## Version 2.4.12 / 2021-06-30

* Add ability to pass project API token as an ENV variable. You can run:
  `export WTI_PROJECT_API_KEY=[my_api_token]`
  `wti pull`

## Version 2.4.11 / 2019-10-22

* Fix for `wti pull` without parameters.

## Version 2.4.10 / 2019-10-21

* New command: `wti mv path/to/file.po newpath/to/file.po` to move a language file
  both on your local working directory and on your WebTranslateIt project.
* Fix: `wti pull something` now doesn’t pull anything if no files match what needs to be pulled. Close #151.

## Version 2.4.9 / 2019-08-07

* Fix issue referencing old `Trollop` library. #149
* Fix issue with SSL certificates. If you encounter any issues you will need to update your CA certificates: https://github.com/AtelierConvivialite/webtranslateit/wiki/Update-CA-certificates

## Version 2.4.8 / 2018-09-06

* Update deprecated gem `Trollop` to `Optimist`.

## Version 2.4.7 / 2018-03-28

* Add an option to .wti file to silence SSL errors.

## Version 2.4.6 / 2018-02-28

* Fix SSL issue.

## Version 2.4.5 / 2017-12-21

* Fix issue pulling multiple files. #142

## Version 2.4.4 / 2017-11-27

* Fix issue on `wti status` command.

## Version 2.4.3 / 2017-11-22

* Clearer error message when no files to push. #136
* New: ability to pull by file name and language. #133
  Example: `wti pull config/locales/app/* -l en`
* New: `wti pull [filepath]` now pulls files matching a
  [glob](https://en.wikipedia.org/wiki/Glob_(programming)) match
  on the files hosted on WebTranslateIt.com (instead of relying on
  shell’s list of files which might not exist on the first pull). Close #137.
  This shouldn’t change existing commands but allows typing something like:
  `wti pull config/locales/*/en.yml` to download only the `en` files.
* Fix: Report error messages when running commands such as:
  - wti rmlocale xxx
  - wti addlocale xxx
  - wti status
  #139

## Version 2.4.2 / 2017-09-28

* Fixed an issue where a file would not be created if its content was empty.

## Version 2.4.1 / 2016-02-03

* `wti status` now returns a status code when a project is not 100% translated or not 100% proofread. #127
  Status codes are:
  - 100 if not 100% translated,
  - 101 if not 100% proofread,
  - 0 if project is 100% translated and proofread.
* `wti init` now returns a successful status code. #126

## Version 2.4.0 / 2015-08-10

* Now returns correct exit codes. `0` if command successful, `1` if any error has occurred.
* Limit the amount of retries to 3 on timeout.

## Version 2.3.4 / 2014-05-23

* Add `--debug` option to turn on debug output.

## Version 2.3.3 / 2014-05-22

* Use longer timeout.

## Version 2.3.1 / 2014-05-07

* The `.wti` configuration file is now parsed by ERB so the API token can be stored in an environment variable instead of in the `.wti` file. #118

## Version 2.3.0 / 2014-04-18

* Deprecate `wti push --all`.
  This command was replaced by `wti push --target`, which is slightly different since it only pushes target locales.
  The `--all` option was deprecated because pushing all source and target files at the same time can cause synchronization issues under some circumstances.
* Add new `wti push --target` command to push target files only.
* Read more about these changes the blog: https://webtranslateit.com/en/blog/posts/264-Updates-to-synching-behaviour

## Version 2.2.2 / 2014-03-13

* Fix deprecation warning. #112

## Version 2.2.1 / 2014-01-16

* New configuration option: `needed_locale`: an array containing all the locales you want to sync with WebTranslateIt. #110

## Version 2.2.0 / 2014-01-10

* Update dependencies.

## Version 2.1.8 / 2013-09-03

* Bug fix on `wti pull`.

## Version 2.1.7 / 2013-08-28

* New: Ability to pull a specific file or directory.
  Examples: `wti pull path/to/file.json` to pull a file.
            `wti pull config/locales/javascript/*` to pull all the files in the `config/locales/javascript directory.
* Bug fixes to autofetch.

## Version 2.1.6 / 2013-08-02

* Commands now display more information, such as the current project’s name.
* Improvements to auto-fetch: reload I18n after fetch, and do not run auto-fetch for static requests.

## Version 2.1.5 / 2013-07-01

* Tweak `wti pull` to use up to 10 threads.

## Version 2.1.4 / 2013-07-01

* Update `WebTranslateIt.fetch_translations`.
* Limit amount of simultaneous HTTP requests to WTI.

## Version 2.1.3 / 2013-04-25

* Display more information about “unavail” error message. #97
* New: add ability to initialize project with a one-liner: `wti init api_token`. #94
* Catch errors when running commands in a directory not containing a .wti file. #98

## Version 2.1.2 / 2013-04-20

* Update my name so it doesn’t contain accentuated characters anymore (seems to make jruby/rubygems 2.0.3 fail to install the gem). #96

## Version 2.1.1 / 2013-04-15

* Upgrade dependency on multipart-post, which includes a few compatibility fixes to ruby 2.0.

## Version 2.0.8 / 2013-04-04

* Update CA cert of the WebTranslateit’s issuer (Rapid SSL). #95.

## Version 2.0.7 / 2013-04-04

* A new version of WebTranslateIt brings instant statistics generation. Statistics are never stale,
  so removed some code that was handling stale stats in `wti status`. #93

## Version 2.0.6 / 2013-03-11

* Remove dependency on JSON. We use `multi_json` instead so wti should now be easier to install.
  (it previously required a C compiler to install).

## Version 2.0.5 / 2013-02-22

* New: Add ability to pass a file path in `wti push`: `wti push path/to/file`. #90.
* Made it a bit clearer that wti push now takes an optional file path.
* Move version file to a string in the .gemspec file.
* Upgrade dependencies

## Version 2.0.4 / 2012-08-08

* New: Add a throbber to indicate the project information is loading.
* New: Display error message when pushing or pulling a language that doesn’t exist in a project.
* Fixed: Compatibility problem with ruby 1.8.6.

## Version 2.0.3 / 2012-06-07

* Fix: String#translation_for('xx') should not return an array of all translations. #88
* Fix: Term#translation_for('xx') should not return an array of all term translations.
* String#find and Term#find now return nil if no element was found with that ID.

## Version 2.0.2 / 2012-06-06

* String, Translation, Term and TermTranslation classes now raise exceptions and display useful error messages. #87
* Implemented pagination for `String#find_all` and `Term#find_all`. This should work seemlessly with no API change.

## Version 2.0.1 / 2012-05-11

* Fix: Issue with saving labels on a string.

## Version 2.0.0 / 2012-04-24

* Add more helpers to `wti init` a project
* Add ability to add a source locale to a project from the command line: the first `wti addlocale xx` sets the source locale.
* `wti add`: Display if there are no new files to add.

## Version 2.0.0.rc4 / 2012-04-23

* Allow instantiating `WebTranslateIt::String` and `WebTranslateIt::Term` using a Hash made of symbols or strings.

## Version 2.0.0.rc3 / 2012-04-19

* Remove deprecated `wti server`.
* Reword command help and output.
* Rework String, Translation, Term and TermTranslation refactoring. Now using a connection persisted as a class instance. See connection.rb. This makes for a nicer syntax.

## Version 2.0.0.rc2 / 2012-04-16

* Backport of compatibility fix for ruby 1.8.7 from 1.x serie.
* Fix issue with new version system, which broke the gem. #86

## Version 2.0.0.rc1 / 2012-04-16 (yanked)

**Important**: This release candidate introduce breaking changes in the String, Translation, Term and TermTranslation APIs. See [Extras](https://github.com/AtelierConvivialite/webtranslateit/wiki/Extras) if you use the String, Translation, Term and TermTranslation APIs to programmatically manage strings, translations and terms.

* Remove undeclared dependency on ActiveSupport. ActiveSupport was required to use the `WebTranslateIt::String`, `Translation`, `Term` and `TermTranslation` classes. #84
* Refactor `WebTranslateIt::String` and `WebTranslateIt::Translation` classes and add specs. #85
* Refactor `WebTranslateIt::Term` and `WebTranslateIt::TermTranslation` classes and add specs.

## Version 1.10.2 / 2012-04-17

* Compatibility fix for ruby 1.8.7.

## Version 1.10.1 / 2012-04-10

* New: Prevent existing master files from being added again on `wti add`.
  This allows to run something like: `ls *.xml | grep -v "\.en" | xargs wti add` without worrying about adding files a second time. Patch submitted by Ivan Kolesnikov <ik@playtox.ru>.
* New: Better error messages. #82.
* New: Add process name to command line tool. #81.
* Fix: Prevents `wti status` from crashing, #83.

## Version 1.10.0 / 2012-03-07

* New: `wti push` only push local files having a different checksum than the ones on WTI server. Patch submitted by Ivan Kolesnikov <ik@playtox.ru>.
* New: `wti push --force` lets you force push files. Patch submitted by Ivan Kolesnikov <ik@playtox.ru>.

## Version 1.9.6 / 2012-03-01

* Support for new `minor_changes` flag on File API. Use with `wti push --minor`.

## Version 1.9.5 / 2012-02-06

* Include classes to connect to [TermBase](http://docs.webtranslateit.com/api/term_base/) and [TermBase Translation](http://docs.webtranslateit.com/api/term_base_translation/) APIs.

## Version 1.9.4 / 2012-01-10

* Bug fix: Prevent `wti` from crashing when pulling from a project having no files.

## Version 1.9.3 / 2011-12-21

* Bug fix: the round(1) used in performance statistics wasn’t compatible with ruby < 1.9.

## Version 1.9.2 / 2011-12-21

* Gem now includes library to connect to [String](http://docs.webtranslateit.com/api/string/) and [Translation](http://docs.webtranslateit.com/api/translation/) APIs, see #74 and #78. (@bray).
* Add `<filename>` placeholder.
* Bug fix: don’t crash when running `wti init` on an empty project.
* Bug fix: File API was returning `102 Continue` error status when fetching a file begin currently imported. It was making subsequent requests fail. The File API now returns `503 Service Unavailable`. Client was updated to handle this status.
* Fix `wti status` command.
* Improvement: truncate `wti pull` performance statistics (`Pulled 10 files in 0.7 seconds at 13.4 files/sec`).
* Fix: Configuration file lookup improvements. Configuration files can now be located in another directory, and `wti` commands don’t have to be executed in the root directory. It is now possible to execute:

  ```
  wti pull
  wti pull -c /Users/edouard/code/test/.wti
  wti pull -c ../.wti
  wti pull -c ~/code/.wti
  ```

## Version 1.9.1 / 2011-12-08

* Add `wti rm` and `wti rmlocale` to CLI help.
* Sort files by name in `wti push`.
* Improve command-line interface. Executing `wti` should now give help.
* Bug fix: TranslationFile timeouts, #77. (@bray).

## Version 1.9.0 / 2011-11-23

* Deprecate `wti server`. This feature was introducing a hard dependency on Sinatra, which is not desirable when embedding `web_translate_it` on a Rails application. `wti server` now lives in a separate gem, `web_translate_it_server`, which depends on the `web_translate_it` gem. To keep using `wti server`, execute: `gem install web_translate_it_server` and run: `wti-server`.

## Version 1.8.4 / 2011-11-14

* Add new command `wti rmlocale locale_code_1 locale_code_2 ...` to delete a locale from a project.
* Add new command `wti rm path_to_file1 path_to_file2 ...` to delete a master file from a project.
* `wti` sends client name and version in custom headers. #73.

## Version 1.8.3 / 2011-11-14

* Bring back `-c` option to specify a configuration file with a specific name. `wti pull -c config/translations.yml` for instance. See #67 and #71.
* `web_translate_it` rubygem now respects [semantic versioning](http://semver.org/). #72.

## Version 1.8.2.3 / 2011-11-09

* Remove `sanitize_locale`. This method was replacing locale codes like `en_US` by `en-US`.
  It is now up to the user to make sure they use the correct locale format.
* Fix minor display bug during wti pull. See #70.

## Version 1.8.2.2 / 2011-11-05

* Add `--low-priority` option to `wti add` command.

## Version 1.8.2.1 / 2011-10-14

* Fix frozen string bug on ruby 1.9.3 (thanks @mikian for the patch).
* Fix: arrays of symbols `ignore_locales: [:en, :fr]` are not being parsed by Psych.
  People should use an array of strings (`ignore_locales: ['en', 'fr']`) or the longer version instead:
  ``` yaml
  ignore_locales:
    - :en
    - :fr
  ```

## Version 1.8.2.0 / 2011-09-12

* `wti pull` downloads files in parallel, using up to 20 threads.
  This makes syncing much faster for projects containing many files (up to 65 files/sec).
* Default configuration file was renamed `.wti`. #67.
  The upgrade process should be seamless. Config file will be renamed if a `config/translation.yml` file is detected.

## Version 1.8.1.9 / 2011-09-07

* Possible fix for encoding issue in .gemspec file, #66
* Removed dependency on `ansi` gem, so wti now installs smoothly on Windows machines.
  Prior to that Windows users had to manually install the `win32console` gem. #62.

## Version 1.8.1.8 / 2011-07-29

* Revert previous commit, which didn’t work. Added an extra step to the Windows installation
  instructions: http://help.webtranslateit.com/kb/tips/how-to-install-wti-on-windows
* Fix broken `WebTranslateIt.fetch_translations`, #63.

## Version 1.8.1.7 / 2011-07-29

* Add dependency on `win32console` for Microsoft Windows users.

## Version 1.8.1.6 / 2011-07-25

* Update multipart-post dependency.
* Only include CA cert of WTI’s SSL certificate issuer. #61.

## Version 1.8.1.5 / 2011-07-19

* Update ansi dependency.
* Bug fix: re-recreate http connection from scratch after SSL certificate verification failure.

## Version 1.8.1.4 / 2011-06-29

* Bug fix: don’t try to modify a frozen object during fall back to non-verified SSL. #60

## Version 1.8.1.3 / 2011-06-24

* `wti` now falls back to non-verified SSL connections if SSL verification cannot be done.

## Version 1.8.1.2 / 2011-06-20

* Bug fix: Disable colors when running under MS Windows. #58
* Bug fix: Don’t verify SSL certificate when running under MS Windows. #57

## Version 1.8.1.0 / 2011-06-08

* Upgrade `multipart-post` dependency.
* Replace `rainbow` dependency by `ansi`, which can also format columns. #55
* Bug fix: `translation.yml` file wasn’t created on new projects.
* New: Gracefully quit on interrupt.
* New command: `wti match`. Displays files matching with the File Manager.
* Improved help commands.

## Version 1.8.0.1 / 2011-06-01

* Fix: SSL certificate verification wasn’t working on some systems (at least Ubuntu).

## Version 1.8.0.0 / 2011-05-31

* New: Faster file transfers using KeepAlive’d connection.
* New: Verify SSL certificate on connection.
* Fix: Display more detailed error messages on unconfigured projects. Ticket #56
* Fix: `wti init` now checks if configuration file is writable. Ticket #35
* Remove rake tasks. Rake tasks are much slower than the `wti executable` and were removed.
  Should you want the rake tasks back, see how to add them in your project
  [on the wiki](https://github.com/AtelierConvivialite/webtranslateit/wiki/Rake-tasks).

## Version 1.7.3.1 / 2011-05-06

* Fix: Broken links on `wti server`.
* Fix: Avoid crashes on blank checksums. Ticket #53
  This bug could happen when the file checksum is not yet calculated by WTI server, typically by doing a wti push, then wti pull too quickly.
* Update Sinatra to 1.2.6.

## Version 1.7.3.0 / 2011-04-12

* New: Compare local file checksum with file checksum from WTI API to determine if file needs downloading.
  We were previously using the date of last modification which can be a little bit unreliable.
* Remove `wti autoconf` and `wti stats`.
  These commands were deprecated in favour of `wti init` and `wti status` (and its alias `wti st`).

## Version 1.7.2.1 / 2011-03-31

* Bug fix: `wti init` fails when configuration file doesn’t exist.
* Add Gemfile for using `web_translate_it` with Bundler.

## Version 1.7.2.0 / 2011-03-10

* Deprecate `wti autoconf` in favour of `wti init`.
* Deprecate `wti stats` in favour of `wti status` and its alias `wti st`.
* Better help and options. Replaced option parser from Choice to Trollop.
* `wti pull -l` can now take several locales separated by spaces.
  For instance: `wti pull -l "en fr ja"`
* `wti push -l` can now take several locales separated by spaces.
  For instance: `wti push -l "en fr"`
* New: Coloured terminal output.
* New: `before_pull` and `after_pull` hooks now work for all kind of `wti pull` (not only within `wti server`).
* New: Added 2 new hooks: `before_push` and `after_push`.

## Version 1.7.1.7 / 2011-03-07

* New: `wti unknow_command` explains how to get help.
* Upgrade Sinatra to 1.2.0.
* New: Increase timeout to 30 seconds to accommodate large projects.

## Version 1.7.1.6 / 2011-02-25

* Fix: Make sure `log` directory exists on `wti server` start up.
* New: Upgrade Sinatra to 1.1.3.

## Version 1.7.1.5 / 2011-02-10

* Fix an issue with `wti server` swallowing all `wti` outputs.

## Version 1.7.1.4 / 2011-02-10

* New: Add `--low_priority` option.
* Update Sinatra and multipart-post dependancies.
* New: Enable logging of `wti server`. Logs will be saved in `log/webtranslateit.log` in your project directory.

## Version 1.7.1.3 / 2011-01-13

* Fix: Bug in `wti add`.

## Version 1.7.1.2 / 2011-01-13

* Fix: server timeout handling on `wti addlocale`.

## Version 1.7.1.1 / 2011-01-13

* New: `wti addlocale locale1 locale2 ...` to create new locales for a project.

## Version 1.7.1.0 / 2010-12-27

* New: TranslationFile#fetch now use file timestamps served by the Project API.
  This makes `wti pull` much faster, especially for projects having a lot of files
* Fix: `wti server` now notice new languages.
  Each page request to `wti server` now reloads the project information from Web Translate It.

## Version 1.7.0.7 / 2010-11-15

* Fix connection problems through a proxy (1.7.0.7.pre)
* Fix eventual problems connecting through an authenticated proxy (1.7.0.7.pre2)

## Version 1.7.0.6 / 2010-09-23

* Makes `wti server` load much faster for projects having a lot of files.
* The web interface now displays before_pull and after_pull hooks to facilitate debugging.
* Ability to do `wti pull -l` from the web interface to update server faster.

## Version 1.7.0.5 / 2010-09-04

* Fixes to make wti compatible with Ruby 1.9.2.

## Version 1.7.0.4 / 2010-06-29

* New: Added support for labels. Only works for `wti push` for now.
  `wti push --label release_week_4` will tag new and changed strings as `release_week_4`.

## Version 1.7.0.3 / 2010-06-08

* New: ability to add several master files at once
  `wti add file1 file2 file3 …`
  `wti add *.yml`.

## Version 1.7.0.2 / 2010-05-31

* Fix bug with file permissions.

## Version 1.7.0.1 / 2010-05-31

* Handle server timeouts more gracefully, and retry request. Set timeout down to 20 secs.
* New: display warning if file is not writable.

## Version 1.7.0 /2010-05-12

* New: `wti server` launch a sinatra app allowing to sync files from a web interface.
  Pinched from Tom Lea’s awesome rack-webtranslate-it, but made less specific.
* Bug fix: `wti autoconf` now create directories correctly if they don’t already exist. #27

## Version 1.6.7 /2010-05-05

* New: `wti add file_path` to create a new master language file on Web Translate It.
  This is only for master language files. Target language files are created server-side,
  and can be updated using `wti push --all`.

## Version 1.6.6 /2010-04-26

* New: `--merge` option to force WTI to perform a merge of this file with its database.
* New: `--ignore_missing` option to force WTI to not obsolete missing strings.

## Version 1.6.5 /2010-04-19

* Enhancement: Remove new line on push/pull result. It now displays `Pulling config/locales/app/fr.yml… 200 OK`.
* Enhancement: `wti stats` now propose to refresh the stats if the stats displayed are stale.
* Bug fix: `wti push` used to crash on non-existent files. Close #24.

## Version 1.6.4 /2010-04-02

* Bug fix: Rake tasks not working

## Version 1.6.3 /2010-04-02

* Bug fix: Don’t rely on active_support only for .blank? Fix issue #23

## Version 1.6.2 /2010-04-01

* Bug fix: ability to run `rake` tasks if Web Translate It is installed as a plugin.
* Fix tests and 1 encoding bug for Ruby 1.9.
* Bug fix: prevents a few crashes when accessing non-configured projects.

## Version 1.6.1 /2010-03-26

* Bug fix: `wti push --all` was using an incorrect list of locales, thus not pushing all files.

## Version 1.6.0 /2010-03-22

* Bug fix: Encoding problem with Ruby 1.9 (Romain Sempé)
* Bug fix: Make rake task create locale directory if it doesn’t exist yet. (Romain Sempé)
* Bug fix: Make the list of ignore locales work for wti pull (it won’t pull the locales you ignore)

* **Breaking update**: The project configuration changed and doesn’t include a list of master language files any longer.
  This makes configuration much simpler. However you must configure the exact file path of your files in
  the File Manager. This allows much more flexibility for the choice of your language file names. Ref #22.

## Version 1.5.2 /2010-03-13

* Only added a man page.

## Version 1.5.1 /2010-03-09

* Add `wti stats`, to fetch the project stats from the stats API endpoint.

## Version 1.5.0 /2010-02-19

Warning, some deprecations in this version.

* Remove `wti fetch` and `wti upload`. It was deprecated in 1.4.7 in favour of `wti pull` and `wti push` respectively.
* `wti push` now only pushes the master language file. Use `wti push --all` to push all or `wti push -l [locale]` to push a specific locale.
* `wti pull` now only pulls the target language files. Use `wti pull --all` to pull all or `wti pull -l [locale]` to pull a specific locale.
* Increase read timeout to 40s — Required for very large projects.
* Bug fix: `wti autoconf` now create directory if it doesn't exist.
* Bug fix: `wti autoconf` now ask the user where are the locale files.

## Version 1.4.7 /2010-02-05

* Add deprecation warning for `wti --fetch`, `wti -f`. These commands will be deprecated in favour of `wti pull`.
* Add deprecation warning for `wti --upload`, `wti -u`. These commands will be deprecated in favour of `wti push`.
* Add -c parameter to specify a configuration file at a custom location.
* Add -l parameter to specify a specific language file to pull or push (only works with `wti pull` and `wti push`).
* Add --force parameter to force Web Translate It to send the language files again, regardless if the current
  language file version is current (this makes `wti pull` very much slower).
* Add `wti autoconf` command to automatically configure your project for Web Translate It.

## Version 1.4.6 /2010-02-04

* Add feedback when using the `wti command`.
* Fix bug where fetch requests were not using the conditional get requests feature.

## Version 1.4.5 /2010-02-02

* Improved documentation
* Web Translate is now an executable: `wti`

## Version 1.4.4 / 2010-02-01

* Add generator to automatically configure your project, given a Web Translate It API key.
* Remove rake trans:config, as configuration is now handled by the generator.

## Version 1.4.3 / 2010-01-09

* Remove colour outputs as it increases code complexity and doesn't add any value.
* Rack middleware now write to the application’s log file instead of just puts-ing
* Better error messages for misconfigured projects

## Version 1.4.2 / 2010-01-07

* Bug fix for `rake trans:config` which was not installing the translation.yml file properly.

## Version 1.4.1 / 2010-01-07

* Rename `rake trans:send[fr_Fr]` to `rake trans:upload[fr_FR]`
* Remove `rake trans:version` task. Instead, version number is displayed in the welcome banner.
* Code refactoring
* More tests

## Version 1.4.0 / 2010-01-06

* The plugin is now a gem

## Version 1.3.0 / 2010-01-05

* Add rack middleware to automatically fetch your translations
* Remove `autofetch` parameter in configuration file as it is better off to leave it to the user to
  include the rack middleware in each environment file.
* Add example of rack middleware for setting up I18n.locale

## Version 1.2.1 / 2010-01-04

* Add some documentation
* More feedback on file upload

## Version 1.2 / 2010-01-04

* New: Ability to **update** language files via PUT requests. Upload brand new language files is not possible at the moment.

## Version 1.1.1 / 2010-01-04

* Fix: locales in exclude list are no longer autofetched when browsing the app in these locales.

## Version 1.1 / 2010-01-04

* Support for multi-files projects.
* Deprecate `rake translation:*` in favour of the shorter form `rake trans`.
* Add task `rake trans:fetch[en_US]` to fetch files locale by locale.
* Add task `rake trans:fetch:all` to fetch all the files for all locales defined in Web Translate It’s web interface.

## Version 1.0.0 / 2009-11-02

* Better support for exceptions.

## Version 0.9.0 / 2009-10-26

* First version, plugin only support download of strings. Strings upload will be available in a later version.
