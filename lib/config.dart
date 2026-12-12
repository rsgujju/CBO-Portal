// Public client settings. The publishable key is safe to ship in the app:
// what each login can see or change is enforced by the database access rules.
const supabaseUrl = 'https://ueylsnqwzlisaajawxkl.supabase.co';
const supabasePublishableKey = 'sb_publishable_6hAnD86ruwgNTlDqPQQtHg_U1d7R3t2';

// Where people open the web portal / download the Android app (set once hosting is live).
const appWebUrl = String.fromEnvironment('APP_WEB_URL', defaultValue: 'https://cbo-portal.pages.dev');
