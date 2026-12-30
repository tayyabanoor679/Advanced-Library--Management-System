-- Keep audit history for key library tables.
CREATE OR REPLACE FUNCTION fn_audit_row()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    v_old JSONB;
    v_new JSONB;
    v_key TEXT;
BEGIN
    IF TG_OP = 'INSERT' THEN
        v_new := to_jsonb(NEW);
        v_key := COALESCE(v_new->>'book_id', v_new->>'member_id',
                          v_new->>'copy_id', v_new->>'loan_id',
                          v_new->>'reservation_id');
        INSERT INTO audit_logs(table_name,operation,record_key,new_data)
        VALUES(TG_TABLE_NAME,TG_OP,v_key,v_new);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        v_old := to_jsonb(OLD); v_new := to_jsonb(NEW);
        v_key := COALESCE(v_new->>'book_id', v_new->>'member_id',
                          v_new->>'copy_id', v_new->>'loan_id',
                          v_new->>'reservation_id');
        INSERT INTO audit_logs(table_name,operation,record_key,old_data,new_data)
        VALUES(TG_TABLE_NAME,TG_OP,v_key,v_old,v_new);
        RETURN NEW;
    ELSE
        v_old := to_jsonb(OLD);
        v_key := COALESCE(v_old->>'book_id', v_old->>'member_id',
                          v_old->>'copy_id', v_old->>'loan_id',
                          v_old->>'reservation_id');
        INSERT INTO audit_logs(table_name,operation,record_key,old_data)
        VALUES(TG_TABLE_NAME,TG_OP,v_key,v_old);
        RETURN OLD;
    END IF;
END; $$;

DROP TRIGGER IF EXISTS trg_audit_books ON books;
CREATE TRIGGER trg_audit_books AFTER INSERT OR UPDATE OR DELETE ON books
FOR EACH ROW EXECUTE FUNCTION fn_audit_row();

DROP TRIGGER IF EXISTS trg_audit_members ON members;
CREATE TRIGGER trg_audit_members AFTER INSERT OR UPDATE OR DELETE ON members
FOR EACH ROW EXECUTE FUNCTION fn_audit_row();

DROP TRIGGER IF EXISTS trg_audit_copies ON book_copies;
CREATE TRIGGER trg_audit_copies AFTER INSERT OR UPDATE OR DELETE ON book_copies
FOR EACH ROW EXECUTE FUNCTION fn_audit_row();

-- Availability summary view
CREATE OR REPLACE VIEW v_book_availability AS
SELECT b.book_id, b.isbn, b.title, c.category_name,
       COUNT(bc.copy_id) FILTER (WHERE bc.copy_status = 'AVAILABLE') AS available_copies,
       COUNT(bc.copy_id) AS total_copies
FROM books b
LEFT JOIN categories c ON c.category_id = b.category_id
LEFT JOIN book_copies bc ON bc.book_id = b.book_id
WHERE b.is_active
GROUP BY b.book_id, b.isbn, b.title, c.category_name;

-- Currently issued books and overdue status
CREATE OR REPLACE VIEW v_active_loans AS
SELECT l.loan_id, m.member_code, m.full_name, b.title, bc.accession_no,
       l.issued_at, l.due_at,
       (l.due_at < CURRENT_DATE) AS is_overdue,
       GREATEST(CURRENT_DATE - l.due_at, 0) AS overdue_days
FROM loans l
JOIN members m ON m.member_id = l.member_id
JOIN book_copies bc ON bc.copy_id = l.copy_id
JOIN books b ON b.book_id = bc.book_id
WHERE l.returned_at IS NULL AND l.loan_status = 'ISSUED';

CREATE OR REPLACE VIEW v_unpaid_fines AS
SELECT f.fine_id, f.member_id, m.member_code, m.full_name,
       f.loan_id, f.amount, f.amount_paid, (f.amount-f.amount_paid) AS balance
FROM fines f JOIN members m ON m.member_id = f.member_id
WHERE f.fine_status IN ('UNPAID','PARTIAL');

-- Issue one available physical copy, locking it against concurrent issue attempts.
CREATE OR REPLACE PROCEDURE issue_book(
    p_copy_id BIGINT, p_member_id BIGINT, p_librarian_id BIGINT,
    p_loan_days INTEGER DEFAULT 14)
LANGUAGE plpgsql AS $$
DECLARE
    v_status VARCHAR(20);
    v_member_active BOOLEAN;
BEGIN
    IF p_loan_days <= 0 THEN RAISE EXCEPTION 'Loan period must be positive'; END IF;

    SELECT is_active INTO v_member_active
    FROM members WHERE member_id = p_member_id;
    IF v_member_active IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Member does not exist or is inactive';
    END IF;

    SELECT copy_status INTO v_status
    FROM book_copies WHERE copy_id = p_copy_id FOR UPDATE;
    IF v_status IS DISTINCT FROM 'AVAILABLE' THEN
        RAISE EXCEPTION 'This copy is not available';
    END IF;

    IF EXISTS (
        SELECT 1 FROM fines
        WHERE member_id = p_member_id AND fine_status IN ('UNPAID','PARTIAL')
          AND amount_paid < amount
    ) THEN
        RAISE EXCEPTION 'Member has unpaid fines; resolve them before issuing';
    END IF;

    UPDATE book_copies SET copy_status = 'ISSUED' WHERE copy_id = p_copy_id;
    INSERT INTO loans(copy_id,member_id,issued_by,due_at)
    VALUES(p_copy_id,p_member_id,p_librarian_id,CURRENT_DATE + p_loan_days);
END; $$;

-- Return a book and assess a configurable per-day overdue fine.
CREATE OR REPLACE PROCEDURE return_book(
    p_loan_id BIGINT, p_librarian_id BIGINT,
    p_fine_per_day NUMERIC DEFAULT 10.00)
LANGUAGE plpgsql AS $$
DECLARE
    v_copy_id BIGINT;
    v_member_id BIGINT;
    v_due DATE;
    v_days INTEGER;
    v_amount NUMERIC(10,2);
BEGIN
    IF p_fine_per_day < 0 THEN RAISE EXCEPTION 'Fine rate cannot be negative'; END IF;

    SELECT copy_id,member_id,due_at INTO v_copy_id,v_member_id,v_due
    FROM loans
    WHERE loan_id = p_loan_id AND returned_at IS NULL AND loan_status = 'ISSUED'
    FOR UPDATE;

    IF v_copy_id IS NULL THEN RAISE EXCEPTION 'Active loan not found'; END IF;

    UPDATE loans SET returned_at = NOW(), received_by = p_librarian_id,
                     loan_status = 'RETURNED'
    WHERE loan_id = p_loan_id;

    UPDATE book_copies SET copy_status = 'AVAILABLE' WHERE copy_id = v_copy_id;

    v_days := GREATEST(CURRENT_DATE - v_due, 0);
    v_amount := v_days * p_fine_per_day;

    IF v_amount > 0 THEN
        INSERT INTO fines(loan_id,member_id,amount)
        VALUES(p_loan_id,v_member_id,v_amount);
    END IF;
END; $$;

-- Register payment against a fine; supports partial payments.
CREATE OR REPLACE PROCEDURE pay_fine(
    p_fine_id BIGINT, p_amount NUMERIC, p_user_id BIGINT,
    p_method VARCHAR(20) DEFAULT 'CASH')
LANGUAGE plpgsql AS $$
DECLARE
    v_amount NUMERIC(10,2);
    v_paid NUMERIC(10,2);
BEGIN
    IF p_amount <= 0 THEN RAISE EXCEPTION 'Payment must be greater than zero'; END IF;

    SELECT amount,amount_paid INTO v_amount,v_paid
    FROM fines WHERE fine_id = p_fine_id FOR UPDATE;
    IF v_amount IS NULL THEN RAISE EXCEPTION 'Fine not found'; END IF;
    IF v_paid + p_amount > v_amount THEN RAISE EXCEPTION 'Payment exceeds fine balance'; END IF;

    INSERT INTO fine_payments(fine_id,amount,received_by,payment_method)
    VALUES(p_fine_id,p_amount,p_user_id,p_method);

    UPDATE fines
    SET amount_paid = amount_paid + p_amount,
        fine_status = CASE WHEN amount_paid + p_amount = amount THEN 'PAID' ELSE 'PARTIAL' END,
        paid_at = CASE WHEN amount_paid + p_amount = amount THEN NOW() ELSE NULL END
    WHERE fine_id = p_fine_id;
END; $$;

-- Place a reservation in queue.
CREATE OR REPLACE PROCEDURE reserve_book(p_book_id BIGINT, p_member_id BIGINT)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM books WHERE book_id=p_book_id AND is_active) THEN
        RAISE EXCEPTION 'Book not found or inactive';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM members WHERE member_id=p_member_id AND is_active) THEN
        RAISE EXCEPTION 'Member not found or inactive';
    END IF;
    IF EXISTS (
        SELECT 1 FROM reservations
        WHERE book_id=p_book_id AND member_id=p_member_id AND reservation_status='WAITING'
    ) THEN RAISE EXCEPTION 'Member already has a waiting reservation for this book'; END IF;

    INSERT INTO reservations(book_id,member_id) VALUES(p_book_id,p_member_id);
END; $$;
