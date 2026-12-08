<?php

return [
    // DEMO ONLY (Requirement 4): true = every e-mail attempt fails, to show the retries and the
    // dead-letter queue. Never active outside APP_ENV=local.
    'simulate_mail_failure' => (bool) env('SIMULATE_MAIL_FAILURE', false),
];