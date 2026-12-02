# FindBack setup
1. Create a free project at supabase.com. Authentication > Providers > Email: keep enabled (turn on "Confirm email").
2. SQL Editor: run `schema.sql`, then do the ADMIN SETUP steps at its bottom (admin@findback.edu / admin@123; the app forces a password change on first login).
3. Project Settings > API: copy Project URL + anon key into the two constants near the top of `index.html`.
4. Authentication > URL Configuration: set Site URL to https://mano-t-207.github.io/findback/ (needed for password-reset links).
5. Replace index.html in your GitHub repo with this one and push. Admin login: https://mano-t-207.github.io/findback/#admin
