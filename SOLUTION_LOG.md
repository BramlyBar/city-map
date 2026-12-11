# Solution Log

> Fill this in as you work. Be honest and specific — we use it to understand how you think, not to judge your speed.

## Approach

How you planned the 3 hours and why.



## Log

| Time | What I did | Tool / AI prompt (summary) | Result | Did I accept, change, or reject the AI output? Why? |
|------|------------|----------------------------|--------|-----------------------------------------------------|
| 15:18–15:28 | Diagnosed and fixed `make deploy` timeout (`helm_release.citymap` `context deadline exceeded`). | Asked AI to inspect the repo and investigate why `make deploy` failed without modifying files. | AI checked `citymap` pods/logs in WSL and traced `citymap-martin` `CrashLoopBackOff` (`function postgis_lib_version() does not exist`) back to `citymap-postgis-0` first-boot logs: `postgis-3.so: undefined symbol: heap_datum_check` due to `code/db/Dockerfile` pinning `postgres:17.11-bookworm` while `apt-get` pulled a newer PGDG `postgresql-17-postgis-3` build. Because `initdb` had already created `pgdata` on the PVC before `001_schema.sql` failed, the restarted DB skipped initialization. Updated `code/db/Dockerfile` to `FROM postgres:17-bookworm` and recreated the cluster/PVC so schema initialization succeeded. | Accepted — root cause was verified directly from `citymap-postgis-0 --previous` logs and switching to `postgres:17-bookworm` resolved the ABI mismatch and unblocked deployment. |

## Where AI was wrong or incomplete

Concrete examples and how you caught them.



## What I'd ask the team

Questions you'd raise with the tech lead, product or the client.


