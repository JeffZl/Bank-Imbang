-- While a bank is copied, its open case takes the time of its first alert.
grant update (opened_at) on core.fraud_cases to bank_admin;
