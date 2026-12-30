INSERT INTO categories(category_name,description) VALUES
('Computer Science','Programming and computing'),
('Literature','Fiction and literary works'),
('Science','Science and technology'),
('History','Historical books')
ON CONFLICT(category_name) DO NOTHING;

INSERT INTO publishers(publisher_name) VALUES
('Oxford University Press'),('Pearson'),('Penguin Books')
ON CONFLICT(publisher_name) DO NOTHING;

INSERT INTO authors(author_name) VALUES
('Thomas H. Cormen'),('J. K. Rowling'),('Stephen Hawking')
ON CONFLICT(author_name) DO NOTHING;

INSERT INTO members(member_code,full_name,email,department,member_type)
VALUES ('STU-001','Sample Student','student@example.com','Computer Science','STUDENT')
ON CONFLICT(member_code) DO NOTHING;

INSERT INTO books(isbn,title,category_id,publisher_id,publication_year,shelf_location)
SELECT '9780262033848','Introduction to Algorithms',c.category_id,p.publisher_id,2009,'CS-A1'
FROM categories c CROSS JOIN publishers p
WHERE c.category_name='Computer Science' AND p.publisher_name='MIT Press'
ON CONFLICT(isbn) DO NOTHING;

-- Add sample physical copies for the sample book, if present.
INSERT INTO book_copies(book_id,accession_no)
SELECT b.book_id,'ACC-0001' FROM books b
WHERE b.isbn='9780262033848'
ON CONFLICT(accession_no) DO NOTHING;
