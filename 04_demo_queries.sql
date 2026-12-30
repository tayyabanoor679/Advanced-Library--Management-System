-- 1. Search catalogue by title
SELECT * FROM books WHERE title ILIKE '%algorithm%';

-- 2. Book availability
SELECT * FROM v_book_availability ORDER BY title;

-- 3. Active loans and overdue status
SELECT * FROM v_active_loans ORDER BY due_at;

-- 4. Unpaid fine balances
SELECT * FROM v_unpaid_fines ORDER BY balance DESC;

-- 5. Issue a book (replace IDs with actual IDs)
-- CALL issue_book(1, 1, 1, 14);

-- 6. Return a loan (replace loan ID and librarian ID)
-- CALL return_book(1, 1, 10.00);

-- 7. Pay part or all of a fine
-- CALL pay_fine(1, 50.00, 1, 'CASH');

-- 8. Reserve a book
-- CALL reserve_book(1, 1);

-- 9. Most borrowed books
SELECT b.title, COUNT(*) AS times_issued
FROM loans l
JOIN book_copies bc ON bc.copy_id=l.copy_id
JOIN books b ON b.book_id=bc.book_id
GROUP BY b.book_id,b.title
ORDER BY times_issued DESC;

-- 10. Monthly loan activity
SELECT DATE_TRUNC('month',issued_at)::DATE AS month,
       COUNT(*) AS loans_issued
FROM loans GROUP BY DATE_TRUNC('month',issued_at)
ORDER BY month DESC;

-- 11. Audit log
SELECT table_name,operation,record_key,changed_by,changed_at
FROM audit_logs ORDER BY changed_at DESC;
