# QuranConnect mobile authentication

Local development only: use the existing users app and an isolated PostgreSQL database.
The versioned endpoints are available through config.mobile_dev_settings only for now. Integrate them with the full configuration after reviewing its secret management.

From backend/ with a Python 3.12 virtual environment:

```sh
python -m pip install -r requirements-mobile-dev.txt
createdb quranconnect_mobile_dev
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
python manage.py runserver 127.0.0.1:8000 --settings=config.mobile_dev_settings
```

If the database already exists, skip createdb. The local config uses the current macOS
user's PostgreSQL role and the Unix socket by default.

All endpoints have the prefix /api/v1/auth/:

| Method | Path | Request |
|---|---|---|
| GET | health/ | none |
| POST | register/ | username, first_name, last_name, email, gender, role, password1, password2 |
| POST | login/ | username, password |
| GET | me/ | Authorization: Token <token> |
| POST | logout/ | Authorization: Token <token> |

Register returns a user record (201); login returns a user record, token and expiry (200).
Roles are student and tutor (shown as Scholar on mobile). Registration does not certify
scholars; verification is a separate workflow. Login rotates the token, expires in 24 hours,
and revokes access to banned or inactive accounts. Only one active mobile token is supported
per user. Logout revokes it (204).

On Android Emulator the host loopback address is 10.0.2.2. Use only disposable test
credentials over local HTTP. Do not expose the development server to other devices.
Before production: use HTTPS, production settings, secure mobile token storage, robust
rate limiting and monitoring, secret management, and audit the existing authentication,
email verification/uniqueness, and scholar approval workflows. The local settings also load the bookings models for the [learning request API](MOBILE_LEARNING.md). Messaging, payments, AI and the other web modules remain disabled.
