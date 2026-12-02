#!/usr/bin/env bash
# Synthetic follow-up rows for the claim/confirm alignment check. Fake values only.
set -euo pipefail
export PATH="$PWD/.cursor/skills/verify-howmuch/bin:$PATH"
post() { control-howmuch http POST "/v1/plans/local-plan/transactions" -d "$1" | python3 -c 'import sys;print(sys.stdin.read()[:230])'; }
post '{"transaction":{"account_id":"acct-credit","date":"2026-11-20","amount":-6710,"payee_name":"Fruit Juice Stall","category_id":"cat-dining","cleared":"uncleared","approved":true}}'
post '{"transaction":{"account_id":"acct-saver","date":"2026-11-20","amount":-123450,"payee_id":"payee_transfer_531bb8ac554ce68959f5","memo":"Travel Card refund run","claim_status":"to_claim","needs_confirmation":true,"cleared":"uncleared","approved":true}}'
post '{"transaction":{"account_id":"acct-everyday","date":"2026-11-20","amount":-2476200,"payee_name":"Example Payee","category_id":"cat-dining","memo":"Example Services Pte Ltd","cleared":"uncleared","approved":true}}'
post '{"transaction":{"account_id":"acct-everyday","date":"2026-11-19","amount":-48900,"payee_name":"Taxi","category_id":"cat-transport","claim_status":"to_claim","cleared":"uncleared","approved":true}}'
post '{"transaction":{"account_id":"acct-everyday","date":"2026-11-19","amount":-312000,"payee_name":"Conference Hotel","category_id":"cat-holiday","memo":"Two nights, client workshop in Penang with breakfast","claim_status":"claimed","claimed_on":"2026-11-10","cleared":"cleared","approved":true}}'
post '{"transaction":{"account_id":"acct-credit","date":"2026-11-18","amount":-95000,"payee_name":"Electricity Retailer","category_id":"cat-utilities","memo":"November estimate","needs_confirmation":true,"cleared":"uncleared","approved":true}}'
post '{"transaction":{"account_id":"acct-credit","date":"2026-11-18","amount":-18300,"payee_name":"Team Lunch","category_id":"cat-dining","memo":"Offsite","claim_status":"to_claim","needs_confirmation":true,"cleared":"uncleared","approved":false}}'
post '{"transaction":{"account_id":"acct-everyday","date":"2026-11-17","amount":4850000,"payee_name":"Employer","category_id":"cat-salary","memo":"Salary","cleared":"cleared","approved":true}}'
