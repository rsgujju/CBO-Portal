# CBO-Portal
This is a portal that will enable residential communities to aggregate their monthly requirements and get better discounts from the vendors - economies of scale principle
This portal is intended to have a wide usage with thousands of users being onboarded after the initial validation is completed
The primary market is India and other regions will be added later
The key ingredient of this portal will be easy of use and needs to be secure as this will integrated with payment gateways
the UI / UX should be simple and easy. The design elements have to be nice and eye pleasing colors.

## Pilot build

One Flutter codebase gives the web portal (manager and vendors) and the Android household app. Supabase holds the data and logins.

| Who | Where | What they do |
| --- | --- | --- |
| Manager | Web portal | Admin: households (add, CSV import, deposits, invite codes), vendors, products, categories, settings, managers. Operations: open cycle, cut-off and consolidate, issue POs, inspect and accept deliveries, bills, record payments, distribution. |
| Vendor | Web portal | Products, pack, MRP, stock and slab prices (form or CSV), shortfall warnings, POs (acknowledge, delivered), payments received. |
| Household | Android app (or web) | Savings dashboard, shop with live community price, cart and order, bills. |

### How logins work
The manager adds a household or vendor; the portal shows an 8-character invite code. The person chooses "Activate your account" and enters their email, the code and a password. Sign-up without a matching open invite is refused by the database.

### Pricing
Slab prices include GST and depend on the community's total units of a product in a cycle. A household pays `slab price + operator share % x (MRP - slab price)`. Households never see slab prices or the operator share; the database only gives them their own price.

### Not in the pilot yet
- Online payment (Paytm): the manager records payments by hand.
- Automatic emails: emails open in the manager's own email app (mailto).
- Real manager email: the pilot manager login uses `manager@abc-apartments.pilot`.

### Database
`supabase/migrations` holds the schema, access rules and workflow functions, in order. `supabase/seed` holds the pilot community.

### Build and publish
`.github/workflows/build.yml` builds the web portal and Android app on every push and publishes `main` to Cloudflare Pages. Repository secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `CBO_KEYSTORE_BASE64`, `CBO_KEYSTORE_PASSWORD`. Optional repository variable `APP_WEB_URL` overrides the portal link used in invite emails (default https://cbo-portal.pages.dev). The Android files are published at `/app/cbo-portal.apk` (most phones) and `/app/cbo-portal-older-phones.apk`.
