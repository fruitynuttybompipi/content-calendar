# Content Calendar

A shared content calendar for your brands: month, week and list views, brand profiles, filters, and owner-only approval.
It is a plain static site (no build step), hosted on GitHub Pages, with data and visuals stored in Supabase (free tier).
Team members sign in with their company Google Workspace account.

## Try it first (demo mode)
While `config.js` is empty, the app runs in demo mode: data is saved only in that browser and the demo owner PIN is `1234`.

## Set up from scratch
1. **Supabase:** create a project (Singapore region is closest to Malaysia).
2. **Database:** in `schema.sql`, edit the two lines under "Your company" (your email domain, and your name and email as owner).
   Paste the whole file into Supabase > SQL Editor and click Run. Do not commit your edited copy.
3. **Google sign-in (Google Cloud console, signed in with your company account):**
   - Create a project. In **Google Auth Platform** (OAuth consent screen), choose **Internal** so only your company's accounts can sign in.
   - Under **Clients**, create a **Web application** client.
     Add `https://<your-user>.github.io` as a JavaScript origin, and `https://<project-ref>.supabase.co/auth/v1/callback` as a redirect URI.
4. **Supabase > Authentication:**
   - **Sign In / Providers > Google:** turn it on, paste the Client ID and Client secret, and save. Turn **Email** off.
   - **URL Configuration:** set Site URL to your site, and add `https://<your-site>/**` as a redirect URL.
5. **config.js:** paste your Supabase project URL and publishable key. Then bump `?v=` on `config.js` in `index.html`.
6. **GitHub Pages:** in the repo, open Settings > Pages and deploy from `main`, `/ (root)`.

## How it works
- **Public view:** anyone with the link can see **approved and posted** posts, read-only, with all their details. Drafts and pending posts stay private. Search engines are asked not to list the site.
- **Team sign in:** only people on the **Team members** list in Settings, using your company email domain, can edit. Anyone else gets the public view.
- **Team:** creates posts, then clicks **Save as draft** or **Submit for approval**. After approval they can **Mark as posted** and add the live link.
- **Owner:** sees **To approve** at the top and clicks **Approve**, or opens a post to send it back with feedback.
  The owner also manages brands and team members in **Settings**. The database enforces all of this.
- **Who did what:** each post shows who created it and who last edited it.
- **Editing an approved post** (caption, visuals, platforms, brand or hashtags) sends it back to Pending approval, unless the owner makes the edit.
  The owner then sees **what changed since they approved it** (old text struck through, new text highlighted, old and new visuals).
- **Assigned to** is required on every post.
- **Updates:** team members see a bell with a count when the owner approves or sends back their posts (posts they created or are assigned to).
- **Telegram alerts (optional):** put each member's Telegram ID in **Settings > Team members** and they get a Telegram message on approval or send-back. Needs PINPIN's `whatsapp.sql` and bot (same Supabase project).
- **Right-click** a day to add a post. Right-click a post to open it, copy its caption, or approve it (owner only). Shift+F10 works from the keyboard.
- **Photos are compressed before upload** to at most 1600px, plus a 480px thumbnail. Videos upload as they are, up to 50 MB.
- **Video links:** paste a Google Drive or YouTube link in the post instead of uploading big videos, to save storage.
- **Storage meter:** Settings shows how much of the free plan's file space (1 GB) and database (0.5 GB) is used. It turns amber at 75% and red at 90%.
- **Dark mode** follows the device setting.

**Updating:** after pulling a new `schema.sql`, run it again in the SQL Editor with your company lines edited. It keeps your posts, brands and team.

## Things to know
- Uploaded images and videos are public to anyone who has their exact link (the links are long and random). The calendar itself needs sign-in.
- Free Supabase projects pause after 7 days with no use.
