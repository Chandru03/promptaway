# Merge into main, and the folder `ios-app/`

**Asked:** Hariharan wasn't shown as a contributor on GitHub, because that list counts only `main`, which had two commits. They asked to merge their work into `main` and keep the iPhone app in a folder called "ios app".

**Changed:** `ios/` is now `ios-app/`, moved with `git mv`, so its history stays. The scripts, checks and notes point there. Older log notes still say `ios/`. Then `ios-app` was merged into `main` with a normal merge.

**For Chandru:** the merge also brings your branches `android-app`, `done-and-live` and `live-polish` into `main`, because the iPhone work was built on them. Pull request #1 is part of it. Nothing in the Android app changed except one comment with a path. Please start new branches from `main`.

**Checked from the new folder:** 186 iPhone checks, 213 Mac checks, and a Release build for the iPhone. It wasn't installed again. Android wasn't built, because Hariharan's Mac has no Java.
