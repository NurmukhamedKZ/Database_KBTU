-- Laboratory Work 10: SQL Transactions and Isolation Levels (PostgreSQL)
--
-- Run block by block, NOT as one script: Task 4-6 and Exercise 3-4 need two
-- sessions. A line "-- Terminal 1" / "-- Terminal 2" says where to run what
-- follows. Keep the order from top to bottom.

-- Terminal 1

-- 3.1 Setup
DROP TABLE IF EXISTS accounts, products, sells CASCADE;

CREATE TABLE accounts (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    balance DECIMAL(10, 2) DEFAULT 0.00
);

CREATE TABLE products (
    id SERIAL PRIMARY KEY,
    shop VARCHAR(100) NOT NULL,
    product VARCHAR(100) NOT NULL,
    price DECIMAL(10, 2) NOT NULL
);

INSERT INTO accounts (name, balance) VALUES
    ('Alice', 1000.00),
    ('Bob', 500.00),
    ('Wally', 750.00);

INSERT INTO products (shop, product, price) VALUES
    ('Joe''s Shop', 'Coke', 2.50),
    ('Joe''s Shop', 'Pepsi', 3.00);


-- ============================================================
-- Task 1: Basic Transaction with COMMIT
-- ============================================================
BEGIN;
UPDATE accounts SET balance = balance - 100.00 WHERE name = 'Alice';
UPDATE accounts SET balance = balance + 100.00 WHERE name = 'Bob';
COMMIT;

SELECT * FROM accounts ORDER BY id;

-- a) Alice = 900.00, Bob = 600.00.
-- b) The two UPDATEs are one logical operation (a transfer). A transaction makes
--    them atomic: both happen or neither does, so money is never lost or created,
--    and other sessions never see the half-done state.
-- c) Without a transaction each UPDATE is committed on its own. A crash between
--    them would leave Alice debited by 100 and Bob not credited: 100 disappears.


-- ============================================================
-- Task 2: Using ROLLBACK
-- ============================================================
BEGIN;
UPDATE accounts SET balance = balance - 500.00 WHERE name = 'Alice';
SELECT * FROM accounts WHERE name = 'Alice';
ROLLBACK;
SELECT * FROM accounts WHERE name = 'Alice';

-- a) 400.00 (900 - 500), visible only inside this transaction.
-- b) 900.00, the UPDATE was undone.
-- c) Wrong user input, a failed check (insufficient funds, out of stock), a
--    constraint violation or error in a later step, a failed payment, a cancelled
--    operation, a deadlock or serialization failure before retrying.


-- ============================================================
-- Task 3: Working with SAVEPOINTs
-- ============================================================
BEGIN;
UPDATE accounts SET balance = balance - 100.00 WHERE name = 'Alice';
SAVEPOINT my_savepoint;
UPDATE accounts SET balance = balance + 100.00 WHERE name = 'Bob';
-- Oops, should transfer to Wally instead
ROLLBACK TO my_savepoint;
UPDATE accounts SET balance = balance + 100.00 WHERE name = 'Wally';
COMMIT;

SELECT * FROM accounts ORDER BY id;

-- a) Alice = 800.00, Bob = 600.00, Wally = 850.00.
-- b) Bob was credited only temporarily, inside the transaction (700.00).
--    ROLLBACK TO my_savepoint undid that UPDATE before COMMIT, so it never became
--    permanent and no other session could see it.
-- c) Only the part after the savepoint is undone; earlier work (Alice's debit) is
--    kept and does not have to be repeated, and everything still commits atomically.


-- ============================================================
-- Task 4: Isolation Level Demonstration
-- ============================================================

-- Scenario A: READ COMMITTED
-- Terminal 1
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- Terminal 2
BEGIN;
DELETE FROM products WHERE shop = 'Joe''s Shop';
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Fanta', 3.50);
COMMIT;
-- Terminal 1
SELECT * FROM products WHERE shop = 'Joe''s Shop';
COMMIT;

-- Restore the original rows so Scenario B starts from the same state
DELETE FROM products WHERE shop = 'Joe''s Shop';
INSERT INTO products (shop, product, price) VALUES
    ('Joe''s Shop', 'Coke', 2.50),
    ('Joe''s Shop', 'Pepsi', 3.00);

-- Scenario B: SERIALIZABLE
-- Terminal 1
BEGIN TRANSACTION ISOLATION LEVEL SERIALIZABLE;
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- Terminal 2
BEGIN;
DELETE FROM products WHERE shop = 'Joe''s Shop';
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Fanta', 3.50);
COMMIT;
-- Terminal 1
SELECT * FROM products WHERE shop = 'Joe''s Shop';
COMMIT;
SELECT * FROM products WHERE shop = 'Joe''s Shop';

-- a) Before Terminal 2 commits: Coke 2.50, Pepsi 3.00.
--    After it commits (same transaction): only Fanta 3.50.
-- b) Coke 2.50 and Pepsi 3.00 both times. Fanta appears only after Terminal 1
--    ends its transaction.
-- c) READ COMMITTED takes a new snapshot for every statement, so a second SELECT
--    sees whatever was committed in between. SERIALIZABLE keeps one snapshot for
--    the whole transaction and guarantees a result equal to some serial order;
--    if that is impossible, a transaction fails with a serialization error and
--    must be retried.


-- ============================================================
-- Task 5: Phantom Read Demonstration
-- ============================================================
-- Terminal 1
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT MAX(price), MIN(price) FROM products WHERE shop = 'Joe''s Shop';
-- Terminal 2
BEGIN;
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Sprite', 4.00);
COMMIT;
-- Terminal 1
SELECT MAX(price), MIN(price) FROM products WHERE shop = 'Joe''s Shop';
COMMIT;
SELECT MAX(price), MIN(price) FROM products WHERE shop = 'Joe''s Shop';

-- a) No. Both SELECTs return MAX = 3.50, MIN = 3.50. After COMMIT the new row is
--    visible: MAX = 4.00.
-- b) A phantom read: a transaction repeats a query with a search condition and
--    gets a different SET of rows, because another transaction committed an
--    INSERT or DELETE of rows matching the condition.
-- c) By the SQL standard only SERIALIZABLE (the standard lets REPEATABLE READ
--    have phantoms). PostgreSQL is stricter: its REPEATABLE READ uses a snapshot,
--    so it prevents phantoms too, which is what we observed.


-- ============================================================
-- Task 6: Dirty Read Demonstration
-- ============================================================
-- Terminal 1
BEGIN TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- Terminal 2
BEGIN;
UPDATE products SET price = 99.99 WHERE product = 'Fanta';
-- Terminal 1
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- Terminal 2
ROLLBACK;
-- Terminal 1
SELECT * FROM products WHERE shop = 'Joe''s Shop';
COMMIT;

-- a) No: in PostgreSQL Fanta stayed 3.50 in all three SELECTs, because
--    READ UNCOMMITTED is implemented as READ COMMITTED. In a DBMS with real
--    READ UNCOMMITTED, Terminal 1 would see 99.99 - a price that was rolled back
--    and never existed, yet might already have been used to charge a customer.
-- b) A dirty read is reading data written by a transaction that has not committed
--    yet (and may still roll back).
-- c) Decisions and calculations could be based on values that never become real,
--    or on half-finished multi-step changes. The performance gain rarely justifies
--    it; it is acceptable only for rough, non-critical statistics.


-- ============================================================
-- Exercise 1: transfer $200 from Bob to Wally only if funds are sufficient
-- ============================================================
CREATE OR REPLACE PROCEDURE transfer(p_from VARCHAR, p_to VARCHAR, p_amount NUMERIC)
AS $$
DECLARE
    v_balance NUMERIC;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'amount must be positive';
    END IF;

    -- FOR UPDATE locks the row, so the balance cannot change after the check
    SELECT balance INTO v_balance FROM accounts WHERE name = p_from FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'account % does not exist', p_from;
    END IF;
    IF v_balance < p_amount THEN
        RAISE EXCEPTION 'insufficient funds: % has %, needs %', p_from, v_balance, p_amount;
    END IF;

    UPDATE accounts SET balance = balance - p_amount WHERE name = p_from;
    UPDATE accounts SET balance = balance + p_amount WHERE name = p_to;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'account % does not exist', p_to;  -- also undoes the debit
    END IF;
END; $$ LANGUAGE plpgsql;

-- Success: Bob 600 -> 400, Wally 850 -> 1050
BEGIN;
CALL transfer('Bob', 'Wally', 200.00);
COMMIT;
SELECT * FROM accounts ORDER BY id;

-- Failure: Bob has only 400, the error aborts the transaction, nothing changes
BEGIN;
CALL transfer('Bob', 'Wally', 1000.00);
ROLLBACK;
SELECT * FROM accounts ORDER BY id;


-- ============================================================
-- Exercise 2: multiple savepoints
-- ============================================================
BEGIN;
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Water', 1.00);
SAVEPOINT sp_inserted;
UPDATE products SET price = 1.50 WHERE shop = 'Joe''s Shop' AND product = 'Water';
SAVEPOINT sp_updated;
DELETE FROM products WHERE shop = 'Joe''s Shop' AND product = 'Water';
ROLLBACK TO sp_inserted;
COMMIT;

SELECT * FROM products ORDER BY id;

-- Final state: Fanta 3.50, Sprite 4.00, Water 1.00.
-- Rolling back to the FIRST savepoint undid both the DELETE and the price UPDATE
-- (and destroyed sp_updated). The INSERT was made before sp_inserted, so it stays
-- with the original price 1.00.


-- ============================================================
-- Exercise 3: two users withdraw 800 from the same account (balance 1000)
-- ============================================================

-- 3A. READ COMMITTED, "read, then write a value computed by the application"
INSERT INTO accounts (name, balance) VALUES ('Shared', 1000.00);
-- Terminal 1
BEGIN ISOLATION LEVEL READ COMMITTED;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Terminal 2
BEGIN ISOLATION LEVEL READ COMMITTED;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Terminal 1
UPDATE accounts SET balance = 1000 - 800 WHERE name = 'Shared';
COMMIT;
-- Terminal 2
UPDATE accounts SET balance = 1000 - 800 WHERE name = 'Shared';
COMMIT;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Result: 200.00, although 1600 was paid out. LOST UPDATE.
-- (READ UNCOMMITTED behaves the same way in PostgreSQL.)

-- 3B. READ COMMITTED with a row lock (SELECT ... FOR UPDATE)
-- Terminal 1
UPDATE accounts SET balance = 1000.00 WHERE name = 'Shared';
BEGIN;
SELECT balance FROM accounts WHERE name = 'Shared' FOR UPDATE;
-- Terminal 2
BEGIN;
SELECT balance FROM accounts WHERE name = 'Shared' FOR UPDATE;  -- waits
-- Terminal 1
UPDATE accounts SET balance = balance - 800 WHERE name = 'Shared';
COMMIT;
-- Terminal 2 (unblocked, now reads 200: not enough, so give up)
ROLLBACK;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Result: 200.00, only one withdrawal. Correct.

-- 3C. REPEATABLE READ
-- Terminal 1
UPDATE accounts SET balance = 1000.00 WHERE name = 'Shared';
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Terminal 2
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Terminal 1
UPDATE accounts SET balance = balance - 800 WHERE name = 'Shared';
-- Terminal 2
UPDATE accounts SET balance = balance - 800 WHERE name = 'Shared';  -- waits
-- Terminal 1
COMMIT;
-- Terminal 2 (ERROR: could not serialize access due to concurrent update)
ROLLBACK;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Result: 200.00. The second transaction is rejected and must be retried.

-- 3D. SERIALIZABLE
-- Terminal 1
UPDATE accounts SET balance = 1000.00 WHERE name = 'Shared';
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Terminal 2
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Terminal 1
UPDATE accounts SET balance = balance - 800 WHERE name = 'Shared';
-- Terminal 2
UPDATE accounts SET balance = balance - 800 WHERE name = 'Shared';  -- waits
-- Terminal 1
COMMIT;
-- Terminal 2 (ERROR: could not serialize access due to concurrent update)
ROLLBACK;
SELECT balance FROM accounts WHERE name = 'Shared';
-- Result: 200.00, same protection as 3C here.
-- Conclusion: READ COMMITTED needs an explicit lock (or a single atomic
-- UPDATE ... WHERE balance >= 800); REPEATABLE READ and SERIALIZABLE detect the
-- conflict themselves, but the application must retry the failed transaction.


-- ============================================================
-- Exercise 4: Sally sees MAX < MIN
-- ============================================================
-- Terminal 1 (Sally)
CREATE TABLE sells (
    shop    VARCHAR(100) NOT NULL,
    product VARCHAR(100) NOT NULL,
    price   DECIMAL(10, 2) NOT NULL,
    PRIMARY KEY (shop, product)
);
INSERT INTO sells VALUES ('Joe''s Shop', 'Coke', 2.50), ('Joe''s Shop', 'Pepsi', 3.00);

-- Problem: no transactions, Joe's changes land between Sally's two queries
-- Terminal 1 (Sally)
SELECT MAX(price) FROM sells WHERE shop = 'Joe''s Shop';
-- Terminal 2 (Joe)
DELETE FROM sells WHERE shop = 'Joe''s Shop';
INSERT INTO sells VALUES ('Joe''s Shop', 'Fanta', 3.50);
-- Terminal 1 (Sally)
SELECT MIN(price) FROM sells WHERE shop = 'Joe''s Shop';
-- Sally sees MAX = 3.00 and MIN = 3.50, i.e. MAX < MIN.

-- Fix: both use transactions
-- Terminal 1 (Sally)
DELETE FROM sells;
INSERT INTO sells VALUES ('Joe''s Shop', 'Coke', 2.50), ('Joe''s Shop', 'Pepsi', 3.00);
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT MAX(price) FROM sells WHERE shop = 'Joe''s Shop';
-- Terminal 2 (Joe)
BEGIN;
DELETE FROM sells WHERE shop = 'Joe''s Shop';
INSERT INTO sells VALUES ('Joe''s Shop', 'Fanta', 3.50);
COMMIT;
-- Terminal 1 (Sally)
SELECT MIN(price) FROM sells WHERE shop = 'Joe''s Shop';
COMMIT;
-- Sally sees MAX = 3.00 and MIN = 2.50: both from the same snapshot.
-- Note: Joe's transaction alone is not enough. It hides the empty/half-done state,
-- but under READ COMMITTED Sally's second query would still see his commit.
-- Sally needs REPEATABLE READ or SERIALIZABLE (or one query: SELECT MAX, MIN).


-- ============================================================
-- Self-Assessment Questions
-- ============================================================
-- 1. ACID, on a bank transfer:
--    Atomicity   - the debit and the credit both happen or neither does.
--    Consistency - constraints hold before and after, e.g. CHECK (balance >= 0)
--                  rejects a transfer that would overdraw the account.
--    Isolation   - a concurrent report does not see money debited but not yet
--                  credited.
--    Durability  - after COMMIT returns, the transfer survives a power failure
--                  (it is in the write-ahead log on disk).
--
-- 2. COMMIT makes all changes of the transaction permanent and visible to others.
--    ROLLBACK discards all of them. Both end the transaction.
--
-- 3. When only part of the work is wrong and the rest should be kept, e.g. one
--    item of a large order or batch fails. ROLLBACK TO also recovers a transaction
--    from an error without ending it.
--
-- 4. Standard (+ means possible):
--                      dirty read   non-repeatable   phantom
--    READ UNCOMMITTED      +              +             +
--    READ COMMITTED        -              +             +
--    REPEATABLE READ       -              -             +
--    SERIALIZABLE          -              -             -
--    Higher levels give stronger guarantees but less concurrency and more
--    aborts/retries. In PostgreSQL READ UNCOMMITTED = READ COMMITTED (default),
--    REPEATABLE READ also prevents phantoms but still allows serialization
--    anomalies such as write skew, which only SERIALIZABLE prevents.
--
-- 5. Reading uncommitted data of another transaction. The standard allows it only
--    at READ UNCOMMITTED (never happens in PostgreSQL).
--
-- 6. The same row read twice in one transaction gives different values because
--    another transaction committed an UPDATE or DELETE in between. Example: a
--    manager reads a price 2.50, someone changes it to 3.00 and commits, the
--    manager reads it again and gets 3.00.
--
-- 7. The same query returns a different set of rows because matching rows were
--    inserted or deleted and committed. Prevented by SERIALIZABLE (and in
--    PostgreSQL also by REPEATABLE READ).
--
-- 8. More throughput: no serialization failures to retry and less overhead for
--    tracking dependencies. Critical spots can be protected individually with
--    FOR UPDATE or atomic UPDATEs.
--
-- 9. Each transaction moves the database between valid states; others see only
--    committed results, and row locks and snapshots stop concurrent writers from
--    silently corrupting each other's work (at a suitable isolation level).
--
-- 10. They are discarded. During crash recovery the transaction is treated as
--     aborted, so its changes are never visible; committed ones are restored
--     from the write-ahead log.


-- ============================================================
-- Conclusion
-- ============================================================
-- A transaction groups statements into one atomic unit: COMMIT keeps it,
-- ROLLBACK cancels it, SAVEPOINT cancels part of it. Isolation levels trade
-- concurrency for protection from dirty, non-repeatable and phantom reads.
-- READ COMMITTED is enough for most work, but "check then write" logic needs row
-- locks or a stricter level with retries. PostgreSQL is stricter than the
-- standard table: it has no dirty reads, and REPEATABLE READ has no phantoms.
