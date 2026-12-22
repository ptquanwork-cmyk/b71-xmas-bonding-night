# B71 Xmas Bonding Night 🎄

Party app for 11 people, Dec 23, 2026 · 6pm. Live: https://b71-xmas-bonding-night.vercel.app

1. **Character**: find your name, tap "This is me", pick one of 12 pixel characters and dress it up.
2. **Dress code**: one spin for red ❤️ or green 💚, split 6/5.
3. **Wishes**: spin to get one person and write them a wish. Nobody gets themselves, everyone receives exactly one, and nobody can read someone else's.
4. **Gift swap**: from 6pm, untick anyone absent and one person taps "Draw for everyone". The wheel spins on every phone at once.
5. **Fun facts**: write 3 fun facts about yourself; the others see them without your name and get one guess each at who it is.

Each person gets a personal code to log back in and edit or delete their character.

Each step has its own Christmas carol (synthesised in the browser, public-domain melodies).

**Host panel** at `/#host` (needs the host code): progress, guest names, freeing a seat, the big-screen wish reader, and a CSV export.

## How it's built

- `index.html`: the whole app (plain HTML/CSS/JS, no build step). English first, Vietnamese underneath.
- `supabase/migrations/`: the database. Tables are locked (RLS on, no grants); every read and write goes through `security definer` functions that check each player's 6-character personal code.

## Run your own copy

1. Create a Supabase project and run the files in `supabase/migrations/` in order.
2. In `index.html`, set `API` to your project URL (`https://<ref>.supabase.co/rest/v1/rpc/`) and `KEY` to its publishable key.
3. Serve the folder (`npx http-server .`) or deploy it to any static host.

The party time and the auto-generated host code (`select host_code from settings`) live in the `settings` table.
