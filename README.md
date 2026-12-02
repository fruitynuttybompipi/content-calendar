# Content Calendar

A shared content calendar for your brands. It has month, week and list views, brand profiles, filters, and owner-only approval.
It is a plain static site (no build step). It is hosted on GitHub Pages, with data and visuals stored in Supabase (free tier).

## Try it first (demo mode)
Open `index.html` through any local web server, or push it to GitHub Pages as it is.
While `config.js` is empty, the app runs in demo mode: data is saved only in that browser. The demo owner PIN is `1234`.

## Go live (about 10 minutes)

1. **Create a Supabase project.** Go to https://supabase.com, choose New project, and pick the Singapore region (closest to Malaysia).
2. **Set your PIN.** Open `schema.sql` and replace `CHANGE-ME` near the bottom with your own approval PIN. Use 6 or more characters.
3. **Run the SQL.** In Supabase, open SQL Editor, choose New query, paste all of `schema.sql`, and click Run.
4. **Copy your keys.** In Supabase, open Project Settings > API. Copy the Project URL and the `anon` `public` key into `config.js`.
5. **Publish on GitHub.**
   - Create a repo (for example `content-calendar`) and upload `index.html`, `config.js` and `README.md`.
     Do not upload `schema.sql` after you put your PIN in it.
   - In the repo, open Settings > Pages, set Source to "Deploy from a branch", choose `main` and `/ (root)`, and save.
   - Your link will be `https://<your-username>.github.io/content-calendar/`. Share it with the team.
6. **Start using it.** Open the link, click **Owner**, and enter your PIN. Then create your brands under **Brands**.

To change the PIN later, run this in the Supabase SQL Editor:
```sql
update private.settings set pin_hash = extensions.crypt('NEW-PIN', extensions.gen_salt('bf')) where id = 1;
```

## How it works
- **Team (anyone with the link):** creates a post, then clicks **Save as draft** or **Submit for approval**.
  After a post is approved, they can click **Mark as posted** and add the live link.
- **Owner (you):** open **Settings** and enter the PIN once on your device. A **To approve** button then appears at the top,
  showing how many posts are waiting. Open it and click **Approve**. To send a post back with feedback, click the post itself.
  The database enforces this, so the team cannot approve a post even by going around the page.
- **Settings (PIN only):** add, edit or delete brands (logo and colour), add or remove team members, and lock the device.
  Team members fill the **Assigned to** list on each post.
- **Editing an approved post:** if someone changes the caption, visuals, platforms, brand or hashtags, the post goes back to Pending approval.
- **Copy buttons:** copy the caption together with the hashtags, ready to paste into each platform.
- **Right-click** a day to add a post on that date. Right-click a post to open it, copy its caption, or approve it (owner only).
  With the keyboard, press Shift+F10 or the Menu key on a focused day or post.
- **Photos are compressed before upload:** resized to at most 1600px and saved as JPEG (PNGs with transparency stay PNG), plus a small 480px thumbnail for the calendar. A message shows how much was saved. Videos upload as they are, up to 50 MB (the free plan limit).
- **Dark mode** follows the device's light or dark setting.

**Updating:** if you already ran `schema.sql`, run the new version again. It keeps your posts and your PIN.

## Things to know
- Anyone who has the link can view and edit, and that includes deleting posts. Share the link only with your team.
- Free GitHub Pages needs a public repo. The app code is public, but the posts are stored in Supabase, not in the repo.
- Free Supabase projects pause after 7 days with no use. Open the dashboard to wake a paused project.
  Free storage is 1 GB, so keep large videos as links in Notes.
