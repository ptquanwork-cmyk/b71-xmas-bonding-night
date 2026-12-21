# B71 Xmas Bonding Night 🎄

Party app for 10 people, Dec 23, 2026 · 6pm. Live: https://b71-xmas-bonding-night.vercel.app

1. **Random Dress Code**: pick a seat, set your full name, dress up a pixel character, then spin for red ❤️ or green 💚 (kept balanced).
2. **Secret Christmas Wishes**: write a short wish to every other member. Wishes stay sealed until party time; the host reads each person's wishes aloud as they open their gift.
3. **Gift Exchange**: bring a wrapped gift with no name. The host numbers the gifts at the party, and one tap draws a gift number for everyone.

## How it's built

- `index.html`: the whole app (plain HTML/CSS/JS, no build step). English first, Vietnamese underneath.
- `supabase/migrations/`: the database. Tables are locked (RLS on, no grants); every read and write goes through `security definer` functions that check each player's 6-character personal code.

## Run your own copy

1. Create a Supabase project and run the files in `supabase/migrations/` in order.
2. In `index.html`, set `API` to your project URL (`https://<ref>.supabase.co/rest/v1/rpc/`) and `KEY` to its publishable key.
3. Serve the folder (`npx http-server .`) or deploy it to any static host.

The party time and seat count live in the `settings` table.
