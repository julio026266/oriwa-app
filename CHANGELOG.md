# Oriwa changelog

## December 2026: stages, verified ticks and captain badges

Video walkthrough: [demo/oriwa-update-stages-badges.mp4](demo/oriwa-update-stages-badges.mp4)

**Database (already live on Supabase, migration `20261203153459_oriwa_stages_badges`)**
- New `stages` table: boda stages and parks managed by Oriwa Host. It starts with 5 stages taken from the existing places.
- `captains.stage_id` / `stage_name`: each captain's stage, kept in step when Host renames a stage.
- `captains.verified_at`: the verified tick, set when KYC is approved and removed when a captain is suspended or rejected.
- `captains.completed_trips`: counted by a trigger, including archived trips.
- New functions `admin_save_stage`, `admin_delete_stage` and `captain_set_stage`. `class_captains`, `app_config` and `admin_snapshot` now return stages and badges.
- 16 new database checks (213 in total).

**Apps**
- **Oriwa Rides:** a green verified tick and badges (Verified, rating, Top rated, trips or "New captain", stage, Safety checked today) on the captain card and the class-car picker.
- **Oriwa Captain:** pick your stage at sign-up from Host's list (or type it if it isn't listed). The home screen shows your own badges and a **Change stage** button.
- **Oriwa Host:** a new **Stages** tab to add, edit, hide or delete stages on the map, with counts per stage. The Captains tab shows the tick, the badges and a **Set stage** button.
- Shared widgets in `oriwa_core/lib/src/badges.dart`: `VerifiedTick`, `VerifiedName`, `OriwaBadge` and `CaptainBadges`.
