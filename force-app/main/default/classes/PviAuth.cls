/**
 * Custom login for the owner's admin site (public LWR site, own login screen).
 * Only a salted SHA-256 hash is stored. A correct login returns a token signed with HMAC-SHA256 (30 days).
 * Every admin action calls require(token). After 5 wrong tries in 15 minutes, logins lock for 15 minutes.
 */
public without sharing class PviAuth {
    public static final Integer MAX_FAILS = 5;
    public static final Integer LOCK_MINUTES = 15;
    public static final Integer TOKEN_DAYS = 30;
    public static final String NEED_LOGIN = 'LOGIN_REQUIRED';

    /** Returns {ok: true, token} or {ok: false, error}. Never throws, so the failed attempt is recorded. */
    public static Map<String, Object> login(String username, String password) {
        Datetime since = Datetime.now().addMinutes(-LOCK_MINUTES);
        Integer fails = [SELECT COUNT() FROM Login_Attempt__c WHERE Ok__c = false AND CreatedDate >= :since];
        if (fails >= MAX_FAILS) {
            return new Map<String, Object>{ 'ok' => false, 'error' => 'Too many wrong tries. Wait ' + LOCK_MINUTES + ' minutes.' };
        }
        PVI_Auth__c a = PVI_Auth__c.getOrgDefaults();
        String u = username == null ? '' : username.trim().toLowerCase();
        Boolean ok = a != null && String.isNotBlank(a.Hash__c) && u == a.Username__c
            && hash(a.Salt__c, password == null ? '' : password) == a.Hash__c;
        insert new Login_Attempt__c(Ok__c = ok, Who__c = u.left(40));
        if (!ok) {
            return new Map<String, Object>{ 'ok' => false, 'error' => 'Wrong username or password.' };
        }
        return new Map<String, Object>{ 'ok' => true, 'token' => sign(Datetime.now().addDays(TOKEN_DAYS).getTime(), a.Secret__c) };
    }

    public static void require(String token) {
        if (!valid(token)) {
            throw new AuraHandledException(NEED_LOGIN);
        }
    }

    public static Boolean valid(String token) {
        PVI_Auth__c a = PVI_Auth__c.getOrgDefaults();
        if (String.isBlank(token) || a == null || String.isBlank(a.Secret__c) || !token.contains('.')) {
            return false;
        }
        String exp = token.substringBefore('.');
        if (!exp.isNumeric() || Long.valueOf(exp) < Datetime.now().getTime()) {
            return false;
        }
        return sign(Long.valueOf(exp), a.Secret__c) == token;
    }

    /** Owner only (anonymous Apex). A new password also rotates the secret, which signs out every device. */
    public static void setPassword(String username, String password) {
        PVI_Auth__c a = PVI_Auth__c.getOrgDefaults();
        if (a == null || a.Id == null) {
            a = new PVI_Auth__c(SetupOwnerId = UserInfo.getOrganizationId());
        }
        a.Username__c = username.trim().toLowerCase();
        a.Salt__c = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
        a.Hash__c = hash(a.Salt__c, password);
        a.Secret__c = EncodingUtil.convertToHex(Crypto.generateAesKey(256));
        upsert a;
    }

    static String hash(String salt, String password) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(salt + ':' + password)));
    }

    static String sign(Long exp, String secret) {
        Blob mac = Crypto.generateMac('hmacSHA256', Blob.valueOf('pvi|' + exp), Blob.valueOf(secret));
        return exp + '.' + EncodingUtil.convertToHex(mac);
    }
}
