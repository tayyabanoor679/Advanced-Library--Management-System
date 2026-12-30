-- Advanced Library Management System | PostgreSQL 14+
CREATE TABLE IF NOT EXISTS library_users (
    user_id BIGSERIAL PRIMARY KEY,
    username VARCHAR(50) UNIQUE NOT NULL,
    password_hash TEXT NOT NULL,
    full_name VARCHAR(120) NOT NULL,
    role VARCHAR(20) NOT NULL CHECK (role IN ('ADMIN','LIBRARIAN')),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS members (
    member_id BIGSERIAL PRIMARY KEY,
    member_code VARCHAR(30) UNIQUE NOT NULL,
    full_name VARCHAR(150) NOT NULL,
    email VARCHAR(150) UNIQUE,
    phone VARCHAR(30),
    department VARCHAR(100),
    member_type VARCHAR(20) NOT NULL DEFAULT 'STUDENT'
        CHECK (member_type IN ('STUDENT','FACULTY','STAFF','EXTERNAL')),
    joined_on DATE NOT NULL DEFAULT CURRENT_DATE,
    expires_on DATE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    CHECK (expires_on IS NULL OR expires_on >= joined_on)
);

CREATE TABLE IF NOT EXISTS authors (
    author_id BIGSERIAL PRIMARY KEY,
    author_name VARCHAR(150) UNIQUE NOT NULL,
    biography TEXT
);

CREATE TABLE IF NOT EXISTS publishers (
    publisher_id BIGSERIAL PRIMARY KEY,
    publisher_name VARCHAR(150) UNIQUE NOT NULL,
    email VARCHAR(150),
    phone VARCHAR(30),
    address TEXT
);

CREATE TABLE IF NOT EXISTS categories (
    category_id BIGSERIAL PRIMARY KEY,
    category_name VARCHAR(100) UNIQUE NOT NULL,
    description TEXT
);

CREATE TABLE IF NOT EXISTS books (
    book_id BIGSERIAL PRIMARY KEY,
    isbn VARCHAR(20) UNIQUE,
    title VARCHAR(250) NOT NULL,
    publisher_id BIGINT REFERENCES publishers(publisher_id) ON DELETE SET NULL,
    category_id BIGINT REFERENCES categories(category_id) ON DELETE SET NULL,
    publication_year INTEGER CHECK (publication_year BETWEEN 1400 AND 2100),
    edition VARCHAR(50),
    language VARCHAR(50) DEFAULT 'English',
    shelf_location VARCHAR(50),
    description TEXT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS book_authors (
    book_id BIGINT NOT NULL REFERENCES books(book_id) ON DELETE CASCADE,
    author_id BIGINT NOT NULL REFERENCES authors(author_id) ON DELETE RESTRICT,
    PRIMARY KEY (book_id, author_id)
);

CREATE TABLE IF NOT EXISTS book_copies (
    copy_id BIGSERIAL PRIMARY KEY,
    book_id BIGINT NOT NULL REFERENCES books(book_id) ON DELETE RESTRICT,
    accession_no VARCHAR(40) UNIQUE NOT NULL,
    copy_status VARCHAR(20) NOT NULL DEFAULT 'AVAILABLE'
        CHECK (copy_status IN ('AVAILABLE','ISSUED','RESERVED','LOST','DAMAGED','WITHDRAWN')),
    acquired_on DATE DEFAULT CURRENT_DATE,
    notes TEXT
);

CREATE TABLE IF NOT EXISTS loans (
    loan_id BIGSERIAL PRIMARY KEY,
    copy_id BIGINT NOT NULL REFERENCES book_copies(copy_id) ON DELETE RESTRICT,
    member_id BIGINT NOT NULL REFERENCES members(member_id) ON DELETE RESTRICT,
    issued_by BIGINT REFERENCES library_users(user_id) ON DELETE SET NULL,
    issued_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    due_at DATE NOT NULL,
    returned_at TIMESTAMPTZ,
    received_by BIGINT REFERENCES library_users(user_id) ON DELETE SET NULL,
    loan_status VARCHAR(20) NOT NULL DEFAULT 'ISSUED'
        CHECK (loan_status IN ('ISSUED','RETURNED','LOST')),
    CHECK (returned_at IS NULL OR returned_at >= issued_at)
);

-- A physical copy can have only one active loan at a time.
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_loan_copy
ON loans(copy_id) WHERE returned_at IS NULL AND loan_status = 'ISSUED';

CREATE TABLE IF NOT EXISTS reservations (
    reservation_id BIGSERIAL PRIMARY KEY,
    book_id BIGINT NOT NULL REFERENCES books(book_id) ON DELETE RESTRICT,
    member_id BIGINT NOT NULL REFERENCES members(member_id) ON DELETE RESTRICT,
    reserved_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ,
    reservation_status VARCHAR(20) NOT NULL DEFAULT 'WAITING'
        CHECK (reservation_status IN ('WAITING','FULFILLED','CANCELLED','EXPIRED')),
    CHECK (expires_at IS NULL OR expires_at >= reserved_at)
);

CREATE INDEX IF NOT EXISTS idx_reservation_queue
ON reservations(book_id, reserved_at) WHERE reservation_status = 'WAITING';

CREATE TABLE IF NOT EXISTS fines (
    fine_id BIGSERIAL PRIMARY KEY,
    loan_id BIGINT NOT NULL UNIQUE REFERENCES loans(loan_id) ON DELETE RESTRICT,
    member_id BIGINT NOT NULL REFERENCES members(member_id) ON DELETE RESTRICT,
    amount NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    amount_paid NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (amount_paid >= 0),
    assessed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    paid_at TIMESTAMPTZ,
    fine_status VARCHAR(20) NOT NULL DEFAULT 'UNPAID'
        CHECK (fine_status IN ('UNPAID','PARTIAL','PAID','WAIVED')),
    CHECK (amount_paid <= amount)
);

CREATE TABLE IF NOT EXISTS fine_payments (
    payment_id BIGSERIAL PRIMARY KEY,
    fine_id BIGINT NOT NULL REFERENCES fines(fine_id) ON DELETE RESTRICT,
    amount NUMERIC(10,2) NOT NULL CHECK (amount > 0),
    received_by BIGINT REFERENCES library_users(user_id) ON DELETE SET NULL,
    paid_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    payment_method VARCHAR(20) DEFAULT 'CASH'
        CHECK (payment_method IN ('CASH','CARD','BANK','OTHER'))
);

CREATE TABLE IF NOT EXISTS audit_logs (
    audit_id BIGSERIAL PRIMARY KEY,
    table_name TEXT NOT NULL,
    operation TEXT NOT NULL,
    record_key TEXT,
    old_data JSONB,
    new_data JSONB,
    changed_by TEXT NOT NULL DEFAULT CURRENT_USER,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_books_title_search
ON books USING GIN (to_tsvector('english', title));
CREATE INDEX IF NOT EXISTS idx_books_category ON books(category_id);
CREATE INDEX IF NOT EXISTS idx_members_name ON members(full_name);
CREATE INDEX IF NOT EXISTS idx_loans_member_status ON loans(member_id, loan_status);
CREATE INDEX IF NOT EXISTS idx_loans_due_date ON loans(due_at) WHERE returned_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_fines_member_status ON fines(member_id, fine_status);
