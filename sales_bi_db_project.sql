/* =====================================================================
   MULTI-BRANCH SALES & BUSINESS INTELLIGENCE  -  MySQL 8.0+ (Workbench)
   Run the whole file once:  Ctrl+Shift+Enter  (Execute All)
   Make sure the tab is CONNECTED to "Local instance MySQL80" first.

   SECTIONS
     1. Database & tables (with indexes)
     2. Triggers (validation, immutable sales lines, hierarchy guard, audit)
     3. Stored procedures
     4. Views (fact view, hierarchy views with recursive CTEs)
     5. Sample data (about 900 sales over Jan 2025 - Nov 2026)
     6. Demo: success cases and rule violations
     7. Reports (window functions, rolling totals, YoY, recursive CTEs)
     8. Query optimization (EXPLAIN before / after indexes)

   Data runs Jan 2025 to Nov 2026 so year-over-year comparisons work.
   Reports use the fixed date @report_date = 2026-11-30.
   ===================================================================== */

SET SQL_SAFE_UPDATES = 0;          -- allows the set-based UPDATE statements in this script
SET SESSION cte_max_recursion_depth = 5000;


/* ---------------------------------------------------------------------
   1. DATABASE & TABLES
   --------------------------------------------------------------------- */
DROP DATABASE IF EXISTS sales_bi_db;
CREATE DATABASE sales_bi_db CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE sales_bi_db;

CREATE TABLE regions (
    region_id         INT AUTO_INCREMENT PRIMARY KEY,
    region_name       VARCHAR(60) NOT NULL UNIQUE,
    region_level      ENUM('Country','Zone','State') NOT NULL,
    parent_region_id  INT NULL,
    CONSTRAINT fk_region_parent FOREIGN KEY (parent_region_id) REFERENCES regions(region_id)
) ENGINE=InnoDB;

CREATE TABLE branches (
    branch_id    INT AUTO_INCREMENT PRIMARY KEY,
    branch_code  VARCHAR(10) NOT NULL UNIQUE,
    branch_name  VARCHAR(80) NOT NULL,
    region_id    INT NOT NULL,
    city         VARCHAR(60) NOT NULL,
    opened_date  DATE NOT NULL,
    is_active    TINYINT(1) NOT NULL DEFAULT 1,
    CONSTRAINT fk_branch_region FOREIGN KEY (region_id) REFERENCES regions(region_id)
) ENGINE=InnoDB;

CREATE TABLE employees (
    employee_id  INT AUTO_INCREMENT PRIMARY KEY,
    full_name    VARCHAR(100) NOT NULL,
    email        VARCHAR(120) NOT NULL UNIQUE,
    job_title    ENUM('Sales Director','Regional Manager','Branch Manager','Sales Executive') NOT NULL,
    manager_id   INT NULL,
    branch_id    INT NOT NULL,
    hire_date    DATE NOT NULL,
    is_active    TINYINT(1) NOT NULL DEFAULT 1,
    CONSTRAINT chk_emp_email   CHECK (email LIKE '%_@_%.__%'),
    CONSTRAINT fk_emp_manager  FOREIGN KEY (manager_id) REFERENCES employees(employee_id),
    CONSTRAINT fk_emp_branch   FOREIGN KEY (branch_id)  REFERENCES branches(branch_id),
    INDEX idx_emp_branch (branch_id, job_title)
) ENGINE=InnoDB;

CREATE TABLE product_categories (
    category_id         INT AUTO_INCREMENT PRIMARY KEY,
    category_name       VARCHAR(60) NOT NULL UNIQUE,
    parent_category_id  INT NULL,
    CONSTRAINT fk_cat_parent FOREIGN KEY (parent_category_id) REFERENCES product_categories(category_id)
) ENGINE=InnoDB;

CREATE TABLE products (
    product_id    INT AUTO_INCREMENT PRIMARY KEY,
    sku           VARCHAR(20)  NOT NULL UNIQUE,
    product_name  VARCHAR(120) NOT NULL,
    category_id   INT NOT NULL,
    unit_price    DECIMAL(10,2) NOT NULL,
    unit_cost     DECIMAL(10,2) NOT NULL,
    is_active     TINYINT(1) NOT NULL DEFAULT 1,
    CONSTRAINT chk_product_money CHECK (unit_price > 0 AND unit_cost >= 0),
    CONSTRAINT fk_product_category FOREIGN KEY (category_id) REFERENCES product_categories(category_id)
) ENGINE=InnoDB;

CREATE TABLE customers (
    customer_id    INT AUTO_INCREMENT PRIMARY KEY,
    customer_name  VARCHAR(120) NOT NULL,
    segment        ENUM('Retail','Corporate','Wholesale') NOT NULL,
    email          VARCHAR(120) NOT NULL UNIQUE,
    city           VARCHAR(60),
    region_id      INT NOT NULL,
    joined_date    DATE NOT NULL,
    CONSTRAINT fk_customer_region FOREIGN KEY (region_id) REFERENCES regions(region_id),
    INDEX idx_customer_segment (segment)
) ENGINE=InnoDB;

CREATE TABLE sales (
    sale_id       INT AUTO_INCREMENT PRIMARY KEY,
    invoice_no    VARCHAR(20) NOT NULL UNIQUE,
    branch_id     INT NOT NULL,
    employee_id   INT NOT NULL,
    customer_id   INT NOT NULL,
    sale_date     DATE NOT NULL,
    status        ENUM('Completed','Cancelled') NOT NULL DEFAULT 'Completed',
    total_amount  DECIMAL(14,2) NOT NULL DEFAULT 0,
    CONSTRAINT fk_sale_branch   FOREIGN KEY (branch_id)   REFERENCES branches(branch_id),
    CONSTRAINT fk_sale_employee FOREIGN KEY (employee_id) REFERENCES employees(employee_id),
    CONSTRAINT fk_sale_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id),
    INDEX idx_sales_branch_date   (branch_id, sale_date),
    INDEX idx_sales_employee_date (employee_id, sale_date),
    INDEX idx_sales_customer_date (customer_id, sale_date)
) ENGINE=InnoDB;

CREATE TABLE sales_items (
    sale_item_id  INT AUTO_INCREMENT PRIMARY KEY,
    sale_id       INT NOT NULL,
    product_id    INT NOT NULL,
    quantity      INT NOT NULL,
    unit_price    DECIMAL(10,2) NOT NULL,
    unit_cost     DECIMAL(10,2) NOT NULL,          -- cost at the time of sale
    discount_pct  DECIMAL(5,2)  NOT NULL DEFAULT 0,
    line_total    DECIMAL(14,2) GENERATED ALWAYS AS
                  (ROUND(quantity * unit_price * (1 - discount_pct / 100), 2)) STORED,
    CONSTRAINT chk_item_qty      CHECK (quantity > 0),
    CONSTRAINT chk_item_discount CHECK (discount_pct BETWEEN 0 AND 30),
    CONSTRAINT fk_item_sale    FOREIGN KEY (sale_id)    REFERENCES sales(sale_id),
    CONSTRAINT fk_item_product FOREIGN KEY (product_id) REFERENCES products(product_id),
    UNIQUE KEY uq_item_sale_product (sale_id, product_id),
    INDEX idx_item_product (product_id)
) ENGINE=InnoDB;

CREATE TABLE returns (
    return_id      INT AUTO_INCREMENT PRIMARY KEY,
    sale_item_id   INT NOT NULL,
    return_type    ENUM('Return','Price Adjustment') NOT NULL,
    return_date    DATE NOT NULL,
    quantity       INT NOT NULL DEFAULT 0,
    refund_amount  DECIMAL(12,2) NOT NULL,
    reason         VARCHAR(100),
    CONSTRAINT chk_return_refund CHECK (refund_amount > 0),
    CONSTRAINT chk_return_qty    CHECK ((return_type = 'Return' AND quantity > 0)
                                     OR (return_type = 'Price Adjustment' AND quantity = 0)),
    CONSTRAINT fk_return_item FOREIGN KEY (sale_item_id) REFERENCES sales_items(sale_item_id),
    INDEX idx_return_date (return_date)
) ENGINE=InnoDB;

CREATE TABLE targets (
    target_id      INT AUTO_INCREMENT PRIMARY KEY,
    employee_id    INT NOT NULL,
    target_month   DATE NOT NULL,                  -- always the 1st of the month
    target_amount  DECIMAL(14,2) NOT NULL,
    CONSTRAINT chk_target_amount CHECK (target_amount > 0),
    CONSTRAINT chk_target_month  CHECK (DAY(target_month) = 1),
    CONSTRAINT fk_target_employee FOREIGN KEY (employee_id) REFERENCES employees(employee_id),
    UNIQUE KEY uq_target (employee_id, target_month)
) ENGINE=InnoDB;

CREATE TABLE commission_rules (
    rule_id              INT AUTO_INCREMENT PRIMARY KEY,
    min_achievement_pct  DECIMAL(6,2) NOT NULL,
    max_achievement_pct  DECIMAL(6,2) NULL,        -- NULL = no upper limit
    commission_rate_pct  DECIMAL(4,2) NOT NULL,
    CONSTRAINT chk_rule_range CHECK (max_achievement_pct IS NULL OR max_achievement_pct > min_achievement_pct)
) ENGINE=InnoDB;

CREATE TABLE commissions (
    commission_id        INT AUTO_INCREMENT PRIMARY KEY,
    employee_id          INT NOT NULL,
    commission_month     DATE NOT NULL,
    net_sales            DECIMAL(14,2) NOT NULL,
    target_amount        DECIMAL(14,2) NOT NULL,
    achievement_pct      DECIMAL(7,2)  NOT NULL,
    commission_rate_pct  DECIMAL(4,2)  NOT NULL,
    commission_amount    DECIMAL(12,2) NOT NULL,
    calculated_on        TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_comm_employee FOREIGN KEY (employee_id) REFERENCES employees(employee_id),
    UNIQUE KEY uq_commission (employee_id, commission_month)
) ENGINE=InnoDB;

-- Summary table: one row per branch and month (fast KPI queries)
CREATE TABLE monthly_branch_summary (
    branch_id        INT NOT NULL,
    month_start      DATE NOT NULL,
    gross_sales      DECIMAL(14,2) NOT NULL DEFAULT 0,
    refunds          DECIMAL(14,2) NOT NULL DEFAULT 0,
    net_sales        DECIMAL(14,2) NOT NULL DEFAULT 0,
    orders_count     INT NOT NULL DEFAULT 0,
    units_sold       INT NOT NULL DEFAULT 0,
    customers_count  INT NOT NULL DEFAULT 0,
    gross_profit     DECIMAL(14,2) NOT NULL DEFAULT 0,
    refreshed_at     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (branch_id, month_start),
    INDEX idx_summary_month (month_start),
    CONSTRAINT fk_summary_branch FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
) ENGINE=InnoDB;

CREATE TABLE invoice_sequence (
    seq_id   TINYINT PRIMARY KEY,
    last_no  INT NOT NULL
) ENGINE=InnoDB;
INSERT INTO invoice_sequence (seq_id, last_no) VALUES (1, 0);

CREATE TABLE audit_log (
    audit_id     INT AUTO_INCREMENT PRIMARY KEY,
    table_name   VARCHAR(50)  NOT NULL,
    record_id    INT          NOT NULL,
    action_type  VARCHAR(30)  NOT NULL,
    old_value    TEXT,
    new_value    TEXT,
    changed_by   VARCHAR(100) NOT NULL,
    changed_at   TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;


/* ---------------------------------------------------------------------
   2. HELPER PROCEDURE + TRIGGERS
   --------------------------------------------------------------------- */
DELIMITER $$

-- Keeps sales.total_amount equal to the sum of its lines (called by a trigger)
CREATE PROCEDURE sp_recalc_sale_total(IN p_sale_id INT)
BEGIN
    UPDATE sales
    SET total_amount = (SELECT COALESCE(SUM(line_total), 0) FROM sales_items WHERE sale_id = p_sale_id)
    WHERE sale_id = p_sale_id;
END$$

-- 2.1 Sale lines: only on Completed sales, and never edited afterwards
CREATE TRIGGER trg_item_before_insert
BEFORE INSERT ON sales_items
FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(10);
    SELECT status INTO v_status FROM sales WHERE sale_id = NEW.sale_id;
    IF v_status IS NULL OR v_status <> 'Completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lines can only be added to a Completed sale';
    END IF;
END$$

CREATE TRIGGER trg_item_after_insert
AFTER INSERT ON sales_items
FOR EACH ROW
BEGIN
    CALL sp_recalc_sale_total(NEW.sale_id);
END$$

CREATE TRIGGER trg_item_before_update
BEFORE UPDATE ON sales_items
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Sale lines cannot be edited. Record a return or adjustment instead';
END$$

CREATE TRIGGER trg_item_before_delete
BEFORE DELETE ON sales_items
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Sale lines cannot be deleted. Cancel the sale or record a return';
END$$

-- 2.2 Sale header: key fields are fixed, a cancelled sale stays cancelled
CREATE TRIGGER trg_sale_before_update
BEFORE UPDATE ON sales
FOR EACH ROW
BEGIN
    IF NEW.branch_id <> OLD.branch_id OR NEW.employee_id <> OLD.employee_id
       OR NEW.customer_id <> OLD.customer_id OR NEW.sale_date <> OLD.sale_date
       OR NEW.invoice_no <> OLD.invoice_no THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale header fields cannot be changed';
    END IF;
    IF OLD.status = 'Cancelled' AND NEW.status <> 'Cancelled' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A cancelled sale cannot be reopened';
    END IF;
END$$

-- 2.3 Returns and adjustments: quantity and refund can never exceed what was sold
CREATE TRIGGER trg_return_before_insert
BEFORE INSERT ON returns
FOR EACH ROW
BEGIN
    DECLARE v_qty      INT;
    DECLARE v_line     DECIMAL(14,2);
    DECLARE v_date     DATE;
    DECLARE v_status   VARCHAR(10);
    DECLARE v_ret_qty  INT DEFAULT 0;
    DECLARE v_refunded DECIMAL(14,2) DEFAULT 0;

    SELECT si.quantity, si.line_total, s.sale_date, s.status
      INTO v_qty, v_line, v_date, v_status
    FROM sales_items si
    JOIN sales s ON s.sale_id = si.sale_id
    WHERE si.sale_item_id = NEW.sale_item_id;

    IF v_qty IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale item not found';
    END IF;
    IF v_status <> 'Completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot return against a cancelled sale';
    END IF;
    IF NEW.return_date < v_date THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Return date is before the sale date';
    END IF;

    SELECT COALESCE(SUM(quantity), 0), COALESCE(SUM(refund_amount), 0)
      INTO v_ret_qty, v_refunded
    FROM returns WHERE sale_item_id = NEW.sale_item_id;

    IF v_ret_qty + NEW.quantity > v_qty THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Return quantity exceeds the quantity sold';
    END IF;
    IF v_refunded + NEW.refund_amount > v_line THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Total refund exceeds the line amount';
    END IF;
END$$

CREATE TRIGGER trg_return_after_insert
AFTER INSERT ON returns
FOR EACH ROW
BEGIN
    INSERT INTO audit_log (table_name, record_id, action_type, old_value, new_value, changed_by)
    VALUES ('returns', NEW.return_id, 'RETURN_RECORDED', NULL,
            CONCAT(NEW.return_type, '; item=', NEW.sale_item_id, '; qty=', NEW.quantity,
                   '; refund=', NEW.refund_amount),
            USER());
END$$

-- 2.4 Hierarchy guard: nobody can report (directly or indirectly) to themselves
CREATE TRIGGER trg_employee_before_update
BEFORE UPDATE ON employees
FOR EACH ROW
BEGIN
    DECLARE v_cycle INT DEFAULT 0;

    IF NEW.manager_id IS NOT NULL AND NEW.manager_id = NEW.employee_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An employee cannot be their own manager';
    END IF;

    IF NEW.manager_id IS NOT NULL AND NOT (OLD.manager_id <=> NEW.manager_id) THEN
        SELECT COUNT(*) INTO v_cycle
        FROM (
            WITH RECURSIVE sub AS (
                SELECT employee_id FROM employees WHERE manager_id = NEW.employee_id
                UNION ALL
                SELECT e.employee_id FROM employees e JOIN sub s ON e.manager_id = s.employee_id
            )
            SELECT employee_id FROM sub
        ) x
        WHERE x.employee_id = NEW.manager_id;

        IF v_cycle > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Invalid manager: this would create a reporting loop';
        END IF;
    END IF;
END$$

CREATE TRIGGER trg_employee_after_update
AFTER UPDATE ON employees
FOR EACH ROW
BEGIN
    IF NOT (OLD.manager_id <=> NEW.manager_id) OR NOT (OLD.branch_id <=> NEW.branch_id)
       OR NOT (OLD.job_title <=> NEW.job_title) THEN
        INSERT INTO audit_log (table_name, record_id, action_type, old_value, new_value, changed_by)
        VALUES ('employees', NEW.employee_id, 'ROLE_CHANGE',
                CONCAT('manager=', COALESCE(OLD.manager_id, 'none'), '; branch=', OLD.branch_id, '; title=', OLD.job_title),
                CONCAT('manager=', COALESCE(NEW.manager_id, 'none'), '; branch=', NEW.branch_id, '; title=', NEW.job_title),
                USER());
    END IF;
END$$

-- 2.5 Audit: target, commission rule and price changes
CREATE TRIGGER trg_target_after_update
AFTER UPDATE ON targets
FOR EACH ROW
BEGIN
    IF NOT (OLD.target_amount <=> NEW.target_amount) THEN
        INSERT INTO audit_log (table_name, record_id, action_type, old_value, new_value, changed_by)
        VALUES ('targets', NEW.target_id, 'TARGET_CHANGE', OLD.target_amount, NEW.target_amount, USER());
    END IF;
END$$

CREATE TRIGGER trg_rule_after_update
AFTER UPDATE ON commission_rules
FOR EACH ROW
BEGIN
    IF NOT (OLD.commission_rate_pct <=> NEW.commission_rate_pct) THEN
        INSERT INTO audit_log (table_name, record_id, action_type, old_value, new_value, changed_by)
        VALUES ('commission_rules', NEW.rule_id, 'RATE_CHANGE',
                OLD.commission_rate_pct, NEW.commission_rate_pct, USER());
    END IF;
END$$

CREATE TRIGGER trg_product_after_update
AFTER UPDATE ON products
FOR EACH ROW
BEGIN
    IF NOT (OLD.unit_price <=> NEW.unit_price) THEN
        INSERT INTO audit_log (table_name, record_id, action_type, old_value, new_value, changed_by)
        VALUES ('products', NEW.product_id, 'PRICE_CHANGE', OLD.unit_price, NEW.unit_price, USER());
    END IF;
END$$

DELIMITER ;


/* ---------------------------------------------------------------------
   3. STORED PROCEDURES
   Every procedure reports its result in the OUT parameter p_message.
   --------------------------------------------------------------------- */
DELIMITER $$

-- 3.1 Add one line to a sale (called inside sp_record_sale's transaction)
CREATE PROCEDURE sp_add_sale_item(
    IN p_sale_id    INT,
    IN p_product_id INT,
    IN p_qty        INT,
    IN p_discount   DECIMAL(5,2)
)
BEGIN
    DECLARE v_price  DECIMAL(10,2) DEFAULT NULL;
    DECLARE v_cost   DECIMAL(10,2);
    DECLARE v_active TINYINT;

    SELECT unit_price, unit_cost, is_active INTO v_price, v_cost, v_active
    FROM products WHERE product_id = p_product_id;

    IF v_price IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product not found';
    END IF;
    IF v_active = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product is not active';
    END IF;
    IF p_qty IS NULL OR p_qty <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quantity must be positive';
    END IF;

    INSERT INTO sales_items (sale_id, product_id, quantity, unit_price, unit_cost, discount_pct)
    VALUES (p_sale_id, p_product_id, p_qty, v_price, v_cost, IFNULL(p_discount, 0));
END$$

-- 3.2 Record a sale (header + up to 3 lines) in ONE transaction
CREATE PROCEDURE sp_record_sale(
    IN  p_branch_id  INT,
    IN  p_employee_id INT,
    IN  p_customer_id INT,
    IN  p_sale_date  DATE,
    IN  p_prod1 INT, IN p_qty1 INT, IN p_disc1 DECIMAL(5,2),
    IN  p_prod2 INT, IN p_qty2 INT, IN p_disc2 DECIMAL(5,2),
    IN  p_prod3 INT, IN p_qty3 INT, IN p_disc3 DECIMAL(5,2),
    OUT p_sale_id    INT,
    OUT p_message    VARCHAR(255)
)
BEGIN
    DECLARE v_err     VARCHAR(255) DEFAULT '';
    DECLARE v_emp_br  INT DEFAULT NULL;
    DECLARE v_title   VARCHAR(30);
    DECLARE v_active  TINYINT;
    DECLARE v_hired   DATE;
    DECLARE v_opened  DATE DEFAULT NULL;
    DECLARE v_br_act  TINYINT;
    DECLARE v_no      INT;
    DECLARE v_total   DECIMAL(14,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    SET p_sale_id = NULL;
    START TRANSACTION;

    SELECT opened_date, is_active INTO v_opened, v_br_act FROM branches WHERE branch_id = p_branch_id;
    IF v_opened IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Branch not found';
    END IF;
    IF v_br_act = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Branch is not active';
    END IF;
    IF p_sale_date < v_opened THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale date is before the branch opened';
    END IF;

    SELECT branch_id, job_title, is_active, hire_date INTO v_emp_br, v_title, v_active, v_hired
    FROM employees WHERE employee_id = p_employee_id;
    IF v_emp_br IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Salesperson not found';
    END IF;
    IF v_emp_br <> p_branch_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Salesperson does not work at this branch';
    END IF;
    IF v_title <> 'Sales Executive' OR v_active = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Salesperson must be an active Sales Executive';
    END IF;
    IF p_sale_date < v_hired THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale date is before the salesperson was hired';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM customers WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
    END IF;
    IF p_prod1 IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'At least one item is required';
    END IF;

    -- next invoice number (the row lock serialises numbering)
    UPDATE invoice_sequence SET last_no = LAST_INSERT_ID(last_no + 1) WHERE seq_id = 1;
    SET v_no = LAST_INSERT_ID();

    INSERT INTO sales (invoice_no, branch_id, employee_id, customer_id, sale_date, status, total_amount)
    VALUES (CONCAT('INV-', DATE_FORMAT(p_sale_date, '%Y%m'), '-', LPAD(v_no, 5, '0')),
            p_branch_id, p_employee_id, p_customer_id, p_sale_date, 'Completed', 0);
    SET p_sale_id = LAST_INSERT_ID();

    CALL sp_add_sale_item(p_sale_id, p_prod1, p_qty1, p_disc1);
    IF p_prod2 IS NOT NULL THEN
        CALL sp_add_sale_item(p_sale_id, p_prod2, p_qty2, p_disc2);
    END IF;
    IF p_prod3 IS NOT NULL THEN
        CALL sp_add_sale_item(p_sale_id, p_prod3, p_qty3, p_disc3);
    END IF;

    SELECT total_amount INTO v_total FROM sales WHERE sale_id = p_sale_id;

    COMMIT;
    SET p_message = CONCAT('SUCCESS: sale ', p_sale_id, ' recorded, total = ', v_total);
END$$

-- 3.3 Cancel a sale (not allowed once something was returned)
CREATE PROCEDURE sp_cancel_sale(IN p_sale_id INT, OUT p_message VARCHAR(255))
BEGIN
    DECLARE v_err    VARCHAR(255) DEFAULT '';
    DECLARE v_status VARCHAR(10)  DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    START TRANSACTION;

    SELECT status INTO v_status FROM sales WHERE sale_id = p_sale_id FOR UPDATE;
    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale not found';
    END IF;
    IF v_status <> 'Completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale is already cancelled';
    END IF;
    IF EXISTS (SELECT 1 FROM returns r JOIN sales_items si ON si.sale_item_id = r.sale_item_id
               WHERE si.sale_id = p_sale_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale has returns and cannot be cancelled';
    END IF;

    UPDATE sales SET status = 'Cancelled' WHERE sale_id = p_sale_id;

    COMMIT;
    SET p_message = 'SUCCESS: sale cancelled';
END$$

-- 3.4 Record a return or a price adjustment
CREATE PROCEDURE sp_add_return(
    IN  p_sale_item_id INT,
    IN  p_type         VARCHAR(20),
    IN  p_qty          INT,
    IN  p_refund       DECIMAL(12,2),
    IN  p_reason       VARCHAR(100),
    IN  p_date         DATE,
    OUT p_message      VARCHAR(255)
)
BEGIN
    DECLARE v_err VARCHAR(255) DEFAULT '';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    START TRANSACTION;
    INSERT INTO returns (sale_item_id, return_type, return_date, quantity, refund_amount, reason)
    VALUES (p_sale_item_id, p_type, p_date, p_qty, p_refund, p_reason);
    COMMIT;
    SET p_message = CONCAT('SUCCESS: ', p_type, ' recorded, refund = ', p_refund);
END$$

-- 3.5 Set or change a monthly target
CREATE PROCEDURE sp_set_target(
    IN  p_employee_id INT,
    IN  p_month       DATE,
    IN  p_amount      DECIMAL(14,2),
    OUT p_message     VARCHAR(255)
)
BEGIN
    DECLARE v_err VARCHAR(255) DEFAULT '';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    START TRANSACTION;
    INSERT INTO targets (employee_id, target_month, target_amount)
    VALUES (p_employee_id, p_month, p_amount)
    ON DUPLICATE KEY UPDATE target_amount = p_amount;
    COMMIT;
    SET p_message = 'SUCCESS: target saved';
END$$

-- 3.6 Move an employee to a new manager (the trigger blocks reporting loops)
CREATE PROCEDURE sp_change_manager(
    IN  p_employee_id    INT,
    IN  p_new_manager_id INT,
    OUT p_message        VARCHAR(255)
)
BEGIN
    DECLARE v_err VARCHAR(255) DEFAULT '';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    START TRANSACTION;
    UPDATE employees SET manager_id = p_new_manager_id WHERE employee_id = p_employee_id;
    COMMIT;
    SET p_message = 'SUCCESS: manager updated';
END$$

-- 3.7 Rebuild the monthly branch summary for a range of months
CREATE PROCEDURE sp_refresh_summary(
    IN  p_from    DATE,
    IN  p_to      DATE,
    OUT p_message VARCHAR(255)
)
BEGIN
    DECLARE v_err   VARCHAR(255) DEFAULT '';
    DECLARE v_start DATE;
    DECLARE v_end   DATE;
    DECLARE v_rows  INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    SET v_start = DATE_SUB(p_from, INTERVAL DAYOFMONTH(p_from) - 1 DAY);
    SET v_end   = DATE_ADD(DATE_SUB(p_to, INTERVAL DAYOFMONTH(p_to) - 1 DAY), INTERVAL 1 MONTH);

    START TRANSACTION;

    DELETE FROM monthly_branch_summary WHERE month_start >= v_start AND month_start < v_end;

    INSERT INTO monthly_branch_summary
           (branch_id, month_start, gross_sales, refunds, net_sales,
            orders_count, units_sold, customers_count, gross_profit)
    WITH sp AS (
        SELECT s.branch_id,
               DATE_SUB(s.sale_date, INTERVAL DAYOFMONTH(s.sale_date) - 1 DAY) AS month_start,
               SUM(si.line_total)                          AS gross,
               SUM(si.quantity)                            AS units,
               COUNT(DISTINCT s.sale_id)                   AS orders_count,
               COUNT(DISTINCT s.customer_id)               AS customers_count,
               SUM(si.line_total - si.quantity * si.unit_cost) AS margin
        FROM sales s
        JOIN sales_items si ON si.sale_id = s.sale_id
        WHERE s.status = 'Completed' AND s.sale_date >= v_start AND s.sale_date < v_end
        GROUP BY s.branch_id, DATE_SUB(s.sale_date, INTERVAL DAYOFMONTH(s.sale_date) - 1 DAY)
    ),
    rp AS (
        SELECT s.branch_id,
               DATE_SUB(r.return_date, INTERVAL DAYOFMONTH(r.return_date) - 1 DAY) AS month_start,
               SUM(r.refund_amount) AS refunds,
               SUM(CASE WHEN r.return_type = 'Return' THEN r.quantity * si.unit_cost ELSE 0 END) AS recovered
        FROM returns r
        JOIN sales_items si ON si.sale_item_id = r.sale_item_id
        JOIN sales s        ON s.sale_id       = si.sale_id
        WHERE s.status = 'Completed' AND r.return_date >= v_start AND r.return_date < v_end
        GROUP BY s.branch_id, DATE_SUB(r.return_date, INTERVAL DAYOFMONTH(r.return_date) - 1 DAY)
    ),
    bm AS (
        SELECT branch_id, month_start FROM sp
        UNION
        SELECT branch_id, month_start FROM rp
    )
    SELECT k.branch_id, k.month_start,
           COALESCE(sp.gross, 0),
           COALESCE(rp.refunds, 0),
           COALESCE(sp.gross, 0) - COALESCE(rp.refunds, 0),
           COALESCE(sp.orders_count, 0),
           COALESCE(sp.units, 0),
           COALESCE(sp.customers_count, 0),
           COALESCE(sp.margin, 0) - COALESCE(rp.refunds, 0) + COALESCE(rp.recovered, 0)
    FROM bm k
    LEFT JOIN sp ON sp.branch_id = k.branch_id AND sp.month_start = k.month_start
    LEFT JOIN rp ON rp.branch_id = k.branch_id AND rp.month_start = k.month_start;

    SET v_rows = ROW_COUNT();
    COMMIT;
    SET p_message = CONCAT('SUCCESS: ', v_rows, ' branch-month row(s) refreshed');
END$$

-- 3.8 Calculate commissions for a range of months using the tiered rules
CREATE PROCEDURE sp_calculate_commissions(
    IN  p_from    DATE,
    IN  p_to      DATE,
    OUT p_message VARCHAR(255)
)
BEGIN
    DECLARE v_err   VARCHAR(255) DEFAULT '';
    DECLARE v_start DATE;
    DECLARE v_end   DATE;
    DECLARE v_rows  INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_err);
    END;

    SET v_start = DATE_SUB(p_from, INTERVAL DAYOFMONTH(p_from) - 1 DAY);
    SET v_end   = DATE_ADD(DATE_SUB(p_to, INTERVAL DAYOFMONTH(p_to) - 1 DAY), INTERVAL 1 MONTH);

    START TRANSACTION;

    DELETE FROM commissions WHERE commission_month >= v_start AND commission_month < v_end;

    INSERT INTO commissions (employee_id, commission_month, net_sales, target_amount,
                             achievement_pct, commission_rate_pct, commission_amount)
    SELECT x.employee_id, x.target_month, x.net, x.target_amount, x.pct,
           r.commission_rate_pct,
           ROUND(GREATEST(x.net, 0) * r.commission_rate_pct / 100, 2)
    FROM (
        SELECT t.employee_id, t.target_month, t.target_amount,
               COALESCE(m.net_sales, 0) AS net,
               GREATEST(ROUND(100 * COALESCE(m.net_sales, 0) / t.target_amount, 2), 0) AS pct
        FROM targets t
        LEFT JOIN vw_employee_month_net m
               ON m.employee_id = t.employee_id AND m.month_start = t.target_month
        WHERE t.target_month >= v_start AND t.target_month < v_end
    ) x
    JOIN commission_rules r
      ON x.pct >= r.min_achievement_pct
     AND (r.max_achievement_pct IS NULL OR x.pct < r.max_achievement_pct);

    SET v_rows = ROW_COUNT();
    COMMIT;
    SET p_message = CONCAT('SUCCESS: ', v_rows, ' commission row(s) calculated');
END$$

-- 3.9 Report: branch KPI, year to date versus the same period last year
CREATE PROCEDURE sp_branch_kpi(IN p_year INT, IN p_month INT)
BEGIN
    DECLARE v_from_cur  DATE;
    DECLARE v_to_cur    DATE;
    DECLARE v_from_prev DATE;
    DECLARE v_to_prev   DATE;

    SET v_from_cur  = MAKEDATE(p_year, 1);
    SET v_to_cur    = DATE(CONCAT(p_year, '-', LPAD(p_month, 2, '0'), '-01'));
    SET v_from_prev = DATE_SUB(v_from_cur, INTERVAL 1 YEAR);
    SET v_to_prev   = DATE_SUB(v_to_cur,   INTERVAL 1 YEAR);

    WITH cur AS (
        SELECT branch_id, SUM(gross_sales) AS gross, SUM(refunds) AS refunds, SUM(net_sales) AS net,
               SUM(orders_count) AS orders, SUM(units_sold) AS units, SUM(gross_profit) AS profit
        FROM monthly_branch_summary
        WHERE month_start BETWEEN v_from_cur AND v_to_cur
        GROUP BY branch_id
    ),
    prev AS (
        SELECT branch_id, SUM(net_sales) AS net
        FROM monthly_branch_summary
        WHERE month_start BETWEEN v_from_prev AND v_to_prev
        GROUP BY branch_id
    ),
    tgt AS (
        SELECT e.branch_id, SUM(t.target_amount) AS target
        FROM targets t
        JOIN employees e ON e.employee_id = t.employee_id
        WHERE t.target_month BETWEEN v_from_cur AND v_to_cur
        GROUP BY e.branch_id
    )
    SELECT b.branch_code, b.branch_name, r.region_name,
           cur.net                                                   AS net_sales,
           cur.orders                                                AS orders,
           ROUND(cur.gross / NULLIF(cur.orders, 0), 2)               AS avg_order_value,
           cur.units                                                 AS units_sold,
           ROUND(100 * cur.profit  / NULLIF(cur.net, 0), 2)          AS margin_pct,
           ROUND(100 * cur.refunds / NULLIF(cur.gross, 0), 2)        AS return_rate_pct,
           tgt.target                                                AS target,
           ROUND(100 * cur.net / NULLIF(tgt.target, 0), 2)           AS achievement_pct,
           prev.net                                                  AS last_year_net,
           ROUND(100 * (cur.net - prev.net) / NULLIF(prev.net, 0), 2) AS yoy_growth_pct,
           RANK() OVER (ORDER BY cur.net DESC)                       AS net_sales_rank
    FROM branches b
    JOIN regions r ON r.region_id = b.region_id
    LEFT JOIN cur  ON cur.branch_id  = b.branch_id
    LEFT JOIN prev ON prev.branch_id = b.branch_id
    LEFT JOIN tgt  ON tgt.branch_id  = b.branch_id
    ORDER BY net_sales_rank;
END$$

-- 3.10 Report: target versus achievement per salesperson for one month
CREATE PROCEDURE sp_target_vs_actual(IN p_year INT, IN p_month INT)
BEGIN
    DECLARE v_month DATE;
    SET v_month = DATE(CONCAT(p_year, '-', LPAD(p_month, 2, '0'), '-01'));

    SELECT b.branch_name, e.full_name AS salesperson,
           t.target_amount,
           COALESCE(m.net_sales, 0)                                         AS net_sales,
           ROUND(100 * COALESCE(m.net_sales, 0) / t.target_amount, 2)       AS achievement_pct,
           COALESCE(m.net_sales, 0) - t.target_amount                       AS gap_to_target,
           CASE WHEN COALESCE(m.net_sales, 0) >= 1.2 * t.target_amount THEN 'Exceptional'
                WHEN COALESCE(m.net_sales, 0) >= t.target_amount       THEN 'Target met'
                WHEN COALESCE(m.net_sales, 0) >= 0.8 * t.target_amount THEN 'Close'
                ELSE 'Below target' END                                     AS performance,
           c.commission_amount,
           RANK() OVER (ORDER BY COALESCE(m.net_sales, 0) / t.target_amount DESC) AS achievement_rank
    FROM targets t
    JOIN employees e ON e.employee_id = t.employee_id
    JOIN branches  b ON b.branch_id   = e.branch_id
    LEFT JOIN vw_employee_month_net m ON m.employee_id = t.employee_id AND m.month_start = t.target_month
    LEFT JOIN commissions c           ON c.employee_id = t.employee_id AND c.commission_month = t.target_month
    WHERE t.target_month = v_month
    ORDER BY achievement_rank;
END$$

-- 3.11 Report: salesperson ranking, year to date
CREATE PROCEDURE sp_salesperson_ranking(IN p_year INT, IN p_month INT)
BEGIN
    DECLARE v_from DATE;
    DECLARE v_to   DATE;
    SET v_from = MAKEDATE(p_year, 1);
    SET v_to   = DATE(CONCAT(p_year, '-', LPAD(p_month, 2, '0'), '-01'));

    WITH ytd AS (
        SELECT e.employee_id, e.full_name, e.branch_id,
               COALESCE(SUM(m.net_sales), 0)   AS net_sales,
               COALESCE(SUM(m.orders), 0)      AS orders
        FROM employees e
        LEFT JOIN vw_employee_month_net m
               ON m.employee_id = e.employee_id AND m.month_start BETWEEN v_from AND v_to
        WHERE e.job_title = 'Sales Executive'
        GROUP BY e.employee_id, e.full_name, e.branch_id
    ),
    tgt AS (
        SELECT employee_id, SUM(target_amount) AS target
        FROM targets WHERE target_month BETWEEN v_from AND v_to
        GROUP BY employee_id
    ),
    comm AS (
        SELECT employee_id, SUM(commission_amount) AS commission
        FROM commissions WHERE commission_month BETWEEN v_from AND v_to
        GROUP BY employee_id
    )
    SELECT b.branch_name, y.full_name AS salesperson, y.net_sales, y.orders,
           ROUND(y.net_sales / NULLIF(y.orders, 0), 2)                 AS avg_order_value,
           ROUND(100 * y.net_sales / NULLIF(t.target, 0), 2)           AS achievement_pct,
           COALESCE(c.commission, 0)                                   AS commission_ytd,
           RANK()       OVER (ORDER BY y.net_sales DESC)               AS overall_rank,
           DENSE_RANK() OVER (PARTITION BY y.branch_id ORDER BY y.net_sales DESC) AS rank_in_branch,
           NTILE(4)     OVER (ORDER BY y.net_sales DESC)               AS quartile
    FROM ytd y
    JOIN branches b ON b.branch_id = y.branch_id
    LEFT JOIN tgt  t ON t.employee_id = y.employee_id
    LEFT JOIN comm c ON c.employee_id = y.employee_id
    ORDER BY overall_rank;
END$$

DELIMITER ;


/* ---------------------------------------------------------------------
   4. VIEWS
   --------------------------------------------------------------------- */

-- Sales fact view: one row per sold line (Completed sales only)
CREATE OR REPLACE VIEW vw_sales_fact AS
SELECT si.sale_item_id, s.sale_id, s.invoice_no, s.sale_date,
       DATE_SUB(s.sale_date, INTERVAL DAYOFMONTH(s.sale_date) - 1 DAY) AS month_start,
       b.branch_id, b.branch_name, st.region_name AS state_name, z.region_name AS zone_name,
       e.employee_id, e.full_name AS salesperson,
       c.customer_id, c.customer_name, c.segment,
       p.product_id, p.sku, p.product_name, pc.category_id, pc.category_name,
       si.quantity, si.unit_price, si.unit_cost, si.discount_pct, si.line_total,
       si.quantity * si.unit_cost                    AS cost_amount,
       si.line_total - si.quantity * si.unit_cost    AS margin
FROM sales_items si
JOIN sales              s  ON s.sale_id      = si.sale_id AND s.status = 'Completed'
JOIN branches           b  ON b.branch_id    = s.branch_id
JOIN regions            st ON st.region_id   = b.region_id
LEFT JOIN regions       z  ON z.region_id    = st.parent_region_id
JOIN employees          e  ON e.employee_id  = s.employee_id
JOIN customers          c  ON c.customer_id  = s.customer_id
JOIN products           p  ON p.product_id   = si.product_id
JOIN product_categories pc ON pc.category_id = p.category_id;

-- Net sales per salesperson and month (gross by sale date, refunds by return date)
CREATE OR REPLACE VIEW vw_employee_month_net AS
SELECT k.employee_id, k.month_start,
       COALESCE(g.gross, 0)                       AS gross_sales,
       COALESCE(f.refunds, 0)                     AS refunds,
       COALESCE(g.gross, 0) - COALESCE(f.refunds, 0) AS net_sales,
       COALESCE(g.orders, 0)                      AS orders
FROM (
    SELECT s.employee_id,
           DATE_SUB(s.sale_date, INTERVAL DAYOFMONTH(s.sale_date) - 1 DAY) AS month_start
    FROM sales s WHERE s.status = 'Completed'
    UNION
    SELECT s.employee_id,
           DATE_SUB(r.return_date, INTERVAL DAYOFMONTH(r.return_date) - 1 DAY)
    FROM returns r
    JOIN sales_items si ON si.sale_item_id = r.sale_item_id
    JOIN sales s        ON s.sale_id       = si.sale_id
    WHERE s.status = 'Completed'
) k
LEFT JOIN (
    SELECT employee_id,
           DATE_SUB(sale_date, INTERVAL DAYOFMONTH(sale_date) - 1 DAY) AS month_start,
           SUM(total_amount) AS gross, COUNT(*) AS orders
    FROM sales WHERE status = 'Completed'
    GROUP BY employee_id, DATE_SUB(sale_date, INTERVAL DAYOFMONTH(sale_date) - 1 DAY)
) g ON g.employee_id = k.employee_id AND g.month_start = k.month_start
LEFT JOIN (
    SELECT s.employee_id,
           DATE_SUB(r.return_date, INTERVAL DAYOFMONTH(r.return_date) - 1 DAY) AS month_start,
           SUM(r.refund_amount) AS refunds
    FROM returns r
    JOIN sales_items si ON si.sale_item_id = r.sale_item_id
    JOIN sales s        ON s.sale_id       = si.sale_id
    WHERE s.status = 'Completed'
    GROUP BY s.employee_id, DATE_SUB(r.return_date, INTERVAL DAYOFMONTH(r.return_date) - 1 DAY)
) f ON f.employee_id = k.employee_id AND f.month_start = k.month_start;

-- Org chart (recursive CTE): who reports to whom
CREATE OR REPLACE VIEW vw_employee_hierarchy AS
WITH RECURSIVE org AS (
    SELECT employee_id, full_name, job_title, manager_id, branch_id,
           0 AS depth,
           CAST(LPAD(employee_id, 3, '0') AS CHAR(200)) AS sort_path,
           CAST(full_name AS CHAR(500))                 AS name_path
    FROM employees
    WHERE manager_id IS NULL
    UNION ALL
    SELECT e.employee_id, e.full_name, e.job_title, e.manager_id, e.branch_id,
           o.depth + 1,
           CONCAT(o.sort_path, '/', LPAD(e.employee_id, 3, '0')),
           CONCAT(o.name_path, ' > ', e.full_name)
    FROM employees e
    JOIN org o ON e.manager_id = o.employee_id
)
SELECT employee_id, full_name, job_title, manager_id, branch_id, depth, sort_path, name_path
FROM org;

-- Category tree (recursive CTE): full path and top-level parent of every category
CREATE OR REPLACE VIEW vw_category_path AS
WITH RECURSIVE tree AS (
    SELECT category_id, category_name, parent_category_id,
           category_id AS root_category_id,
           category_name AS root_name,
           0 AS depth,
           CAST(category_name AS CHAR(300)) AS full_path
    FROM product_categories
    WHERE parent_category_id IS NULL
    UNION ALL
    SELECT c.category_id, c.category_name, c.parent_category_id,
           t.root_category_id, t.root_name, t.depth + 1,
           CONCAT(t.full_path, ' > ', c.category_name)
    FROM product_categories c
    JOIN tree t ON c.parent_category_id = t.category_id
)
SELECT category_id, category_name, parent_category_id, root_category_id, root_name, depth, full_path
FROM tree;


/* ---------------------------------------------------------------------
   5. SAMPLE DATA
   --------------------------------------------------------------------- */
INSERT INTO regions (region_id, region_name, region_level, parent_region_id) VALUES
(1, 'India',       'Country', NULL),
(2, 'South Zone',  'Zone',    1),
(3, 'West Zone',   'Zone',    1),
(4, 'Tamil Nadu',  'State',   2),
(5, 'Karnataka',   'State',   2),
(6, 'Kerala',      'State',   2),
(7, 'Maharashtra', 'State',   3),
(8, 'Gujarat',     'State',   3);

INSERT INTO branches (branch_id, branch_code, branch_name, region_id, city, opened_date) VALUES
(1, 'BR-CHN', 'Chennai Central',     4, 'Chennai',    '2020-01-01'),
(2, 'BR-CBE', 'Coimbatore Hub',      4, 'Coimbatore', '2021-06-01'),
(3, 'BR-BLR', 'Bengaluru Tech Park', 5, 'Bengaluru',  '2022-03-01'),
(4, 'BR-KOC', 'Kochi Marine Drive',  6, 'Kochi',      '2023-01-01'),
(5, 'BR-MUM', 'Mumbai Andheri',      7, 'Mumbai',     '2023-09-01'),
(6, 'BR-AMD', 'Ahmedabad SG Road',   8, 'Ahmedabad',  '2025-06-01');

-- Employees: explicit IDs so the reporting lines are easy to read
INSERT INTO employees (employee_id, full_name, email, job_title, manager_id, branch_id, hire_date) VALUES
( 1, 'Anand Subramanian', 'anand.s@bizcorp.com',    'Sales Director',   NULL, 1, '2018-01-15'),
( 2, 'Revathi Narayanan', 'revathi.n@bizcorp.com',  'Regional Manager', 1,    1, '2018-06-01'),
( 3, 'Harish Deshmukh',   'harish.d@bizcorp.com',   'Regional Manager', 1,    5, '2019-02-01'),
( 4, 'Kavitha Raman',     'kavitha.r@bizcorp.com',  'Branch Manager',   2,    1, '2019-04-01'),
( 5, 'Suresh Pillai',     'suresh.p@bizcorp.com',   'Branch Manager',   2,    2, '2021-06-01'),
( 6, 'Deepa Hegde',       'deepa.h@bizcorp.com',    'Branch Manager',   2,    3, '2022-03-01'),
( 7, 'Joseph Mathew',     'joseph.m@bizcorp.com',   'Branch Manager',   2,    4, '2023-01-01'),
( 8, 'Rohit Kulkarni',    'rohit.k@bizcorp.com',    'Branch Manager',   3,    5, '2023-09-01'),
( 9, 'Nirali Patel',      'nirali.p@bizcorp.com',   'Branch Manager',   3,    6, '2025-04-20'),
(10, 'Arjun Prakash',     'arjun.p@bizcorp.com',    'Sales Executive',  4,    1, '2023-02-01'),
(11, 'Meera Krishnan',    'meera.k@bizcorp.com',    'Sales Executive',  4,    1, '2023-05-15'),
(12, 'Vignesh Kumar',     'vignesh.k@bizcorp.com',  'Sales Executive',  5,    2, '2023-03-01'),
(13, 'Pooja Lakshmi',     'pooja.l@bizcorp.com',    'Sales Executive',  5,    2, '2023-08-01'),
(14, 'Rakesh Gowda',      'rakesh.g@bizcorp.com',   'Sales Executive',  6,    3, '2023-04-01'),
(15, 'Sneha Rao',         'sneha.r@bizcorp.com',    'Sales Executive',  6,    3, '2023-09-01'),
(16, 'Anil Varghese',     'anil.v@bizcorp.com',     'Sales Executive',  7,    4, '2023-06-01'),
(17, 'Fathima Nazar',     'fathima.n@bizcorp.com',  'Sales Executive',  7,    4, '2024-01-10'),
(18, 'Prashant Joshi',    'prashant.j@bizcorp.com', 'Sales Executive',  8,    5, '2023-10-01'),
(19, 'Ishita Shah',       'ishita.s@bizcorp.com',   'Sales Executive',  8,    5, '2024-02-01'),
(20, 'Tarun Mehta',       'tarun.m@bizcorp.com',    'Sales Executive',  9,    6, '2025-05-10'),
(21, 'Komal Desai',       'komal.d@bizcorp.com',    'Sales Executive',  9,    6, '2025-05-10');

INSERT INTO product_categories (category_id, category_name, parent_category_id) VALUES
( 1, 'Electronics',      NULL),
( 2, 'Mobiles',          1),
( 3, 'Laptops',          1),
( 4, 'Accessories',      1),
( 5, 'Home Appliances',  NULL),
( 6, 'Kitchen',          5),
( 7, 'Cleaning',         5),
( 8, 'Furniture',        NULL),
( 9, 'Office Furniture', 8),
(10, 'Home Furniture',   8);

INSERT INTO products (sku, product_name, category_id, unit_price, unit_cost) VALUES
('MOB-001', 'Nova X5 Smartphone',     2, 24999.00, 19500.00),
('MOB-002', 'Zenith Lite Smartphone', 2, 12999.00, 10200.00),
('LAP-001', 'Zenith Book 14 Laptop',  3, 54999.00, 46000.00),
('LAP-002', 'Nova Pro 16 Laptop',     3, 89999.00, 76000.00),
('ACC-001', 'Nova Wireless Earbuds',  4,  2499.00,  1300.00),
('ACC-002', 'Zenith Power Bank',      4,  1499.00,   800.00),
('ACC-003', 'Nova Smart Watch',       4,  4999.00,  3000.00),
('KIT-001', 'Aroma Mixer Grinder',    6,  3499.00,  2300.00),
('KIT-002', 'Aroma Induction Cooktop',6,  2799.00,  1900.00),
('CLN-001', 'Aroma Vacuum Cleaner',   7,  6499.00,  4600.00),
('CLN-002', 'Aroma Robot Mop',        7, 12999.00,  9800.00),
('OFF-001', 'ErgoPro Office Chair',   9,  7499.00,  4800.00),
('OFF-002', 'ErgoPro Standing Desk',  9, 15999.00, 11200.00),
('HOM-001', 'HomeNest Sofa Set',     10, 32999.00, 22500.00),
('HOM-002', 'HomeNest Dining Table', 10, 18999.00, 12500.00),
('HOM-003', 'HomeNest Bookshelf',    10,  5999.00,  3600.00);

INSERT INTO commission_rules (min_achievement_pct, max_achievement_pct, commission_rate_pct) VALUES
(  0.00,  80.00, 0.50),
( 80.00, 100.00, 1.00),
(100.00, 120.00, 1.50),
(120.00,   NULL, 2.00);

-- 40 customers: 20 Retail, 12 Corporate, 8 Wholesale
INSERT INTO customers (customer_name, segment, email, city, region_id, joined_date)
WITH RECURSIVE n AS (
    SELECT 1 AS i
    UNION ALL
    SELECT i + 1 FROM n WHERE i < 40
)
SELECT CASE
           WHEN i <= 20 THEN CONCAT(ELT(1 + MOD(i, 10), 'Arun','Divya','Karthik','Meena','Ravi',
                                        'Sangeetha','Vikram','Lavanya','Imran','Nisha'), ' ',
                                    ELT(1 + MOD(i * 3, 10), 'Kumar','Iyer','Rajan','Selvam','Menon',
                                        'Pillai','Sethu','Gopal','Fernando','Nair'))
           WHEN i <= 32 THEN CONCAT(ELT(1 + MOD(i, 6), 'Apex','Bluewave','Crestline','Deltacore',
                                        'Evergreen','Fusion'), ' Systems Pvt Ltd ', LPAD(i, 2, '0'))
           ELSE              CONCAT(ELT(1 + MOD(i, 4), 'Sri Balaji','Gupta','Royal','Metro'),
                                    ' Traders ', LPAD(i, 2, '0'))
       END,
       CASE WHEN i <= 20 THEN 'Retail' WHEN i <= 32 THEN 'Corporate' ELSE 'Wholesale' END,
       CONCAT('customer', LPAD(i, 2, '0'), '@mail.com'),
       ELT(1 + MOD(i, 5), 'Chennai', 'Bengaluru', 'Kochi', 'Mumbai', 'Ahmedabad'),
       4 + MOD(i, 5),
       DATE_ADD('2023-01-01', INTERVAL i * 15 DAY)
FROM n;

-- Sales headers: one row per (month, branch, slot), Jan 2025 - Nov 2026.
-- More slots in Oct/Nov (festive season) and in 2026 (growth). Ahmedabad starts Jun 2025.
INSERT INTO sales (sale_id, invoice_no, branch_id, employee_id, customer_id, sale_date, status, total_amount)
WITH RECURSIVE m AS (
    SELECT 0 AS mi
    UNION ALL
    SELECT mi + 1 FROM m WHERE mi < 22
),
sl AS (
    SELECT 1 AS s
    UNION ALL
    SELECT s + 1 FROM sl WHERE s < 14
),
execs AS (
    SELECT employee_id, branch_id,
           ROW_NUMBER() OVER (PARTITION BY branch_id ORDER BY employee_id) AS rn
    FROM employees
    WHERE job_title = 'Sales Executive'
),
slots AS (
    SELECT DATE_ADD('2025-01-01', INTERVAL m.mi MONTH) AS month_start, b.branch_id, sl.s
    FROM m
    JOIN branches b
      ON b.opened_date < DATE_ADD(DATE_ADD('2025-01-01', INTERVAL m.mi MONTH), INTERVAL 1 MONTH)
    JOIN sl
      ON sl.s <= 4
               + IF(MONTH(DATE_ADD('2025-01-01', INTERVAL m.mi MONTH)) IN (10, 11), 3, 0)
               + IF(YEAR(DATE_ADD('2025-01-01', INTERVAL m.mi MONTH)) = 2026, 2, 0)
               + MOD(b.branch_id, 3)
),
numbered AS (
    SELECT month_start, branch_id,
           ROW_NUMBER() OVER (ORDER BY month_start, branch_id, s) AS r
    FROM slots
),
dated AS (
    SELECT r, branch_id, DATE_ADD(month_start, INTERVAL MOD(r * 7, 27) DAY) AS sale_date
    FROM numbered
)
SELECT d.r,
       CONCAT('INV-', DATE_FORMAT(d.sale_date, '%Y%m'), '-', LPAD(d.r, 5, '0')),
       d.branch_id,
       x.employee_id,
       1 + MOD(d.r * 13, 40),
       d.sale_date,
       'Completed',
       0
FROM dated d
JOIN execs x ON x.branch_id = d.branch_id AND x.rn = 1 + MOD(d.r, 2)
ORDER BY d.r;

UPDATE invoice_sequence SET last_no = (SELECT MAX(sale_id) FROM sales) WHERE seq_id = 1;

-- Sale lines: 1 to 3 items per sale. Corporate and wholesale customers buy bigger
-- quantities with bigger discounts. A temporary copy of the sales list is used
-- because the line trigger updates the sales table.
CREATE TEMPORARY TABLE tmp_sales_gen AS
SELECT s.sale_id, s.sale_date, c.segment
FROM sales s
JOIN customers c ON c.customer_id = s.customer_id;

INSERT INTO sales_items (sale_id, product_id, quantity, unit_price, unit_cost, discount_pct)
WITH RECURSIVE k AS (
    SELECT 1 AS seq
    UNION ALL
    SELECT seq + 1 FROM k WHERE seq < 3
)
SELECT g.sale_id, p.product_id,
       (1 + MOD(g.sale_id * k.seq, 3) + IF(YEAR(g.sale_date) = 2026 AND MOD(g.sale_id, 2) = 0, 1, 0))
         * CASE g.segment WHEN 'Wholesale' THEN 3 WHEN 'Corporate' THEN 2 ELSE 1 END,
       p.unit_price, p.unit_cost,
       CASE g.segment WHEN 'Wholesale' THEN 8 WHEN 'Corporate' THEN 5 ELSE MOD(g.sale_id, 3) * 2 END
FROM tmp_sales_gen g
JOIN k ON k.seq <= 1 + MOD(g.sale_id, 3)
JOIN products p ON p.product_id = 1 + MOD(g.sale_id + k.seq * 7, 16)
ORDER BY g.sale_id, k.seq;

DROP TEMPORARY TABLE tmp_sales_gen;

-- About 2% of the sales were cancelled
UPDATE sales SET status = 'Cancelled' WHERE MOD(sale_id, 47) = 0;

-- Returns (every 17th line, 1 unit) and price adjustments (every 53rd line, 5%)
INSERT INTO returns (sale_item_id, return_type, return_date, quantity, refund_amount, reason)
SELECT si.sale_item_id, 'Return',
       LEAST(DATE_ADD(s.sale_date, INTERVAL 3 + MOD(si.sale_item_id, 10) DAY), '2026-11-30'),
       1,
       ROUND(si.unit_price * (1 - si.discount_pct / 100), 2),
       ELT(1 + MOD(si.sale_item_id, 4), 'Defective product', 'Wrong item delivered',
                                        'Changed mind', 'Damaged in transit')
FROM sales_items si
JOIN sales s ON s.sale_id = si.sale_id
WHERE s.status = 'Completed' AND MOD(si.sale_item_id, 17) = 0
ORDER BY si.sale_item_id;

INSERT INTO returns (sale_item_id, return_type, return_date, quantity, refund_amount, reason)
SELECT si.sale_item_id, 'Price Adjustment',
       LEAST(DATE_ADD(s.sale_date, INTERVAL 2 DAY), '2026-11-30'),
       0,
       ROUND(si.line_total * 0.05, 2),
       'Price match'
FROM sales_items si
JOIN sales s ON s.sale_id = si.sale_id
WHERE s.status = 'Completed' AND MOD(si.sale_item_id, 53) = 0
ORDER BY si.sale_item_id;

-- Monthly targets for every salesperson from their first month at an open branch
INSERT INTO targets (employee_id, target_month, target_amount)
WITH RECURSIVE m AS (
    SELECT 0 AS mi
    UNION ALL
    SELECT mi + 1 FROM m WHERE mi < 22
)
SELECT e.employee_id,
       DATE_ADD('2025-01-01', INTERVAL m.mi MONTH),
       GREATEST(ROUND(COALESCE(a.net_sales, 0) * (0.80 + MOD(e.employee_id * 3 + m.mi, 8) * 0.07), -2), 50000)
FROM employees e
JOIN branches b ON b.branch_id = e.branch_id
JOIN m
  ON e.hire_date < DATE_ADD(DATE_ADD('2025-01-01', INTERVAL m.mi MONTH), INTERVAL 1 MONTH)
 AND b.opened_date < DATE_ADD(DATE_ADD('2025-01-01', INTERVAL m.mi MONTH), INTERVAL 1 MONTH)
LEFT JOIN vw_employee_month_net a
       ON a.employee_id = e.employee_id
      AND a.month_start = DATE_ADD('2025-01-01', INTERVAL m.mi MONTH)
WHERE e.job_title = 'Sales Executive';

-- Summary table and commissions for all closed months (Jan 2025 - Oct 2026)
CALL sp_refresh_summary('2025-01-01', '2026-11-30', @m);
CALL sp_calculate_commissions('2025-01-01', '2026-10-01', @m);

-- Remove the audit rows created while loading
TRUNCATE TABLE audit_log;


/* ---------------------------------------------------------------------
   6. DEMO - success cases and rule violations
   --------------------------------------------------------------------- */

-- 6.1 A valid sale: Chennai (branch 1), salesperson 10, customer 5, 2 items
CALL sp_record_sale(1, 10, 5, '2026-11-28',
                    1, 2, 0,        -- 2 x Nova X5 Smartphone
                    5, 3, 5,        -- 3 x Earbuds with 5% discount
                    NULL, NULL, NULL,
                    @demo_sale, @m);
SELECT @m AS valid_sale_result;

SELECT invoice_no, sale_date, total_amount, status FROM sales WHERE sale_id = @demo_sale;

-- 6.2 Salesperson from another branch (fails)
CALL sp_record_sale(1, 12, 5, '2026-11-28', 1, 1, 0, NULL, NULL, NULL, NULL, NULL, NULL, @s, @m);
SELECT @m AS wrong_branch_test;

-- 6.3 Discount above the 30% limit (fails, the whole sale is rolled back)
CALL sp_record_sale(1, 10, 5, '2026-11-28', 1, 1, 45, NULL, NULL, NULL, NULL, NULL, NULL, @s, @m);
SELECT @m AS discount_limit_test;

-- 6.4 Unknown product (fails)
CALL sp_record_sale(1, 10, 5, '2026-11-28', 999, 1, 0, NULL, NULL, NULL, NULL, NULL, NULL, @s, @m);
SELECT @m AS unknown_product_test;

-- 6.5 Sale before the branch opened (fails)
CALL sp_record_sale(6, 20, 5, '2025-01-15', 1, 1, 0, NULL, NULL, NULL, NULL, NULL, NULL, @s, @m);
SELECT @m AS before_opening_test;

-- 6.6 Returns: valid, too many units (fails), refund larger than the line (fails)
SET @demo_item = (SELECT MIN(sale_item_id) FROM sales_items WHERE sale_id = @demo_sale);
CALL sp_add_return(@demo_item, 'Return', 1, 24999.00, 'Changed mind', '2026-11-29', @m);
SELECT @m AS return_result;
CALL sp_add_return(@demo_item, 'Return', 5, 24999.00, 'Too many', '2026-11-29', @m);
SELECT @m AS over_return_test;
CALL sp_add_return(@demo_item, 'Price Adjustment', 0, 99999.00, 'Too large', '2026-11-29', @m);
SELECT @m AS over_refund_test;

-- 6.7 Cancel: blocked when returns exist, allowed on a fresh sale
CALL sp_cancel_sale(@demo_sale, @m);
SELECT @m AS cancel_with_return_test;
CALL sp_record_sale(1, 11, 7, '2026-11-28', 8, 1, 0, NULL, NULL, NULL, NULL, NULL, NULL, @s2, @m);
CALL sp_cancel_sale(@s2, @m);
SELECT @m AS cancel_result;

-- 6.8 Hierarchy guard (recursive CTE inside a trigger)
CALL sp_change_manager(1, 10, @m);          -- Sales Director under a salesperson = loop
SELECT @m AS reporting_loop_test;
CALL sp_change_manager(10, 5, @m);          -- move Arjun to the Coimbatore manager
SELECT @m AS manager_change_result;
CALL sp_change_manager(10, 4, @m);          -- and back
SELECT @m AS manager_restore_result;

-- 6.9 Change a target, then run November commissions
CALL sp_set_target(10, '2026-11-01', 450000, @m);
SELECT @m AS target_result;
CALL sp_refresh_summary('2026-11-01', '2026-11-30', @m);
SELECT @m AS summary_refresh;
CALL sp_calculate_commissions('2026-11-01', '2026-11-30', @m);
SELECT @m AS commission_run;

-- 6.10 Audit trail of the demo
SELECT audit_id, table_name, record_id, action_type, old_value, new_value
FROM audit_log
ORDER BY audit_id;

-- 6.11 Rules enforced by triggers. Run these yourself, one at a time (each fails):
-- UPDATE sales_items SET quantity = 99 WHERE sale_item_id = 1;     -- Sale lines cannot be edited
-- DELETE FROM sales_items WHERE sale_item_id = 1;                  -- Sale lines cannot be deleted
-- UPDATE sales SET sale_date = '2020-01-01' WHERE sale_id = 1;     -- Sale header fields cannot be changed
-- UPDATE sales SET status = 'Completed' WHERE MOD(sale_id,47)=0;   -- A cancelled sale cannot be reopened


/* ---------------------------------------------------------------------
   7. REPORTS
   --------------------------------------------------------------------- */
SET @report_date = '2026-11-30';

-- REPORT 1: Branch KPI report, year to date (Jan-Nov 2026) versus Jan-Nov 2025
CALL sp_branch_kpi(2026, 11);

-- REPORT 2a: Target versus achievement per salesperson, October 2026
CALL sp_target_vs_actual(2026, 10);

-- REPORT 2b: Branch target versus achievement by month with year-to-date totals
WITH branch_month AS (
    SELECT e.branch_id, t.target_month,
           SUM(t.target_amount)             AS target,
           SUM(COALESCE(m.net_sales, 0))    AS net_sales
    FROM targets t
    JOIN employees e ON e.employee_id = t.employee_id
    LEFT JOIN vw_employee_month_net m
           ON m.employee_id = t.employee_id AND m.month_start = t.target_month
    WHERE t.target_month >= '2026-01-01' AND t.target_month <= '2026-10-01'
    GROUP BY e.branch_id, t.target_month
)
SELECT b.branch_code, DATE_FORMAT(bm.target_month, '%Y-%m') AS month,
       bm.target, bm.net_sales,
       ROUND(100 * bm.net_sales / bm.target, 2) AS achievement_pct,
       SUM(bm.target)    OVER (PARTITION BY bm.branch_id ORDER BY bm.target_month) AS ytd_target,
       SUM(bm.net_sales) OVER (PARTITION BY bm.branch_id ORDER BY bm.target_month) AS ytd_net_sales,
       ROUND(100 * SUM(bm.net_sales) OVER (PARTITION BY bm.branch_id ORDER BY bm.target_month)
                 / SUM(bm.target)    OVER (PARTITION BY bm.branch_id ORDER BY bm.target_month), 2) AS ytd_achievement_pct
FROM branch_month bm
JOIN branches b ON b.branch_id = bm.branch_id
ORDER BY b.branch_code, bm.target_month;

-- REPORT 3: Salesperson ranking, year to date
CALL sp_salesperson_ranking(2026, 11);

-- REPORT 4: Monthly growth: month-on-month, year-on-year, rolling 3 and 12 months, year to date
WITH monthly AS (
    SELECT month_start,
           SUM(net_sales)    AS net_sales,
           SUM(orders_count) AS orders,
           SUM(gross_profit) AS profit
    FROM monthly_branch_summary
    GROUP BY month_start
)
SELECT DATE_FORMAT(month_start, '%Y-%m') AS month,
       net_sales, orders,
       ROUND(100 * (net_sales - LAG(net_sales, 1)  OVER (ORDER BY month_start))
                 / NULLIF(LAG(net_sales, 1)  OVER (ORDER BY month_start), 0), 2) AS mom_growth_pct,
       ROUND(100 * (net_sales - LAG(net_sales, 12) OVER (ORDER BY month_start))
                 / NULLIF(LAG(net_sales, 12) OVER (ORDER BY month_start), 0), 2) AS yoy_growth_pct,
       SUM(net_sales) OVER (ORDER BY month_start ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)  AS rolling_3m_total,
       ROUND(AVG(net_sales) OVER (ORDER BY month_start ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2) AS rolling_3m_avg,
       SUM(net_sales) OVER (ORDER BY month_start ROWS BETWEEN 11 PRECEDING AND CURRENT ROW) AS rolling_12m_total,
       SUM(net_sales) OVER (PARTITION BY YEAR(month_start) ORDER BY month_start)            AS ytd_net_sales
FROM monthly
ORDER BY month_start;

-- REPORT 5a: Customer segment analysis (January 2025 onwards)
WITH cust AS (
    SELECT c.customer_id, c.segment,
           COUNT(s.sale_id)                    AS orders,
           COALESCE(SUM(s.total_amount), 0)    AS gross,
           MAX(s.sale_date)                    AS last_purchase
    FROM customers c
    LEFT JOIN sales s ON s.customer_id = c.customer_id AND s.status = 'Completed'
    GROUP BY c.customer_id, c.segment
),
refund AS (
    SELECT s.customer_id, SUM(r.refund_amount) AS refunds
    FROM returns r
    JOIN sales_items si ON si.sale_item_id = r.sale_item_id
    JOIN sales s        ON s.sale_id       = si.sale_id
    WHERE s.status = 'Completed'
    GROUP BY s.customer_id
),
cn AS (
    SELECT cu.*, cu.gross - COALESCE(rf.refunds, 0) AS net
    FROM cust cu
    LEFT JOIN refund rf ON rf.customer_id = cu.customer_id
)
SELECT segment,
       COUNT(*)                                               AS customers,
       SUM(CASE WHEN orders > 0 THEN 1 ELSE 0 END)            AS active_customers,
       SUM(orders)                                            AS orders,
       SUM(net)                                               AS net_sales,
       ROUND(SUM(gross) / NULLIF(SUM(orders), 0), 2)          AS avg_order_value,
       ROUND(SUM(orders) / COUNT(*), 1)                       AS orders_per_customer,
       ROUND(100 * SUM(CASE WHEN orders >= 2 THEN 1 ELSE 0 END) / COUNT(*), 1) AS repeat_customer_pct,
       ROUND(100 * SUM(net) / SUM(SUM(net)) OVER (), 2)       AS share_of_net_sales_pct,
       ROUND(AVG(DATEDIFF(@report_date, last_purchase)), 1)   AS avg_days_since_last_purchase
FROM cn
GROUP BY segment
ORDER BY net_sales DESC;

-- REPORT 5b: Top 3 customers in each segment (ROW_NUMBER)
WITH cust AS (
    SELECT c.customer_id, c.customer_name, c.segment,
           COUNT(s.sale_id)                 AS orders,
           COALESCE(SUM(s.total_amount), 0) AS gross
    FROM customers c
    LEFT JOIN sales s ON s.customer_id = c.customer_id AND s.status = 'Completed'
    GROUP BY c.customer_id, c.customer_name, c.segment
),
ranked AS (
    SELECT cust.*,
           ROW_NUMBER() OVER (PARTITION BY segment ORDER BY gross DESC) AS rn
    FROM cust
)
SELECT segment, rn AS position, customer_name, orders, gross AS gross_sales
FROM ranked
WHERE rn <= 3
ORDER BY segment, rn;

-- REPORT 5c: Quarterly net sales by segment (conditional aggregation)
SELECT CONCAT(YEAR(s.sale_date), '-Q', QUARTER(s.sale_date)) AS quarter,
       SUM(CASE WHEN c.segment = 'Retail'    THEN s.total_amount ELSE 0 END) AS retail,
       SUM(CASE WHEN c.segment = 'Corporate' THEN s.total_amount ELSE 0 END) AS corporate,
       SUM(CASE WHEN c.segment = 'Wholesale' THEN s.total_amount ELSE 0 END) AS wholesale,
       SUM(s.total_amount) AS total
FROM sales s
JOIN customers c ON c.customer_id = s.customer_id
WHERE s.status = 'Completed'
GROUP BY YEAR(s.sale_date), QUARTER(s.sale_date)
ORDER BY YEAR(s.sale_date), QUARTER(s.sale_date);

-- REPORT 6: Product profitability with ranking and ABC class
WITH item_stats AS (
    SELECT si.product_id, SUM(si.quantity) AS units, SUM(si.line_total) AS revenue,
           SUM(si.quantity * si.unit_cost) AS cogs
    FROM sales_items si
    JOIN sales s ON s.sale_id = si.sale_id AND s.status = 'Completed'
    GROUP BY si.product_id
),
ret_stats AS (
    SELECT si.product_id,
           SUM(CASE WHEN r.return_type = 'Return' THEN r.quantity ELSE 0 END)                   AS returned_units,
           SUM(r.refund_amount)                                                                 AS refunds,
           SUM(CASE WHEN r.return_type = 'Return' THEN r.quantity * si.unit_cost ELSE 0 END)    AS recovered_cost
    FROM returns r
    JOIN sales_items si ON si.sale_item_id = r.sale_item_id
    JOIN sales s        ON s.sale_id       = si.sale_id AND s.status = 'Completed'
    GROUP BY si.product_id
),
calc AS (
    SELECT p.product_id, p.sku, p.product_name, pc.category_id, pc.category_name,
           i.units, i.revenue,
           COALESCE(rs.refunds, 0)                          AS refunds,
           i.revenue - COALESCE(rs.refunds, 0)              AS net_revenue,
           i.cogs - COALESCE(rs.recovered_cost, 0)          AS net_cost,
           (i.revenue - COALESCE(rs.refunds, 0)) - (i.cogs - COALESCE(rs.recovered_cost, 0)) AS profit,
           COALESCE(rs.returned_units, 0)                   AS returned_units
    FROM products p
    JOIN product_categories pc ON pc.category_id = p.category_id
    JOIN item_stats i          ON i.product_id   = p.product_id
    LEFT JOIN ret_stats rs     ON rs.product_id  = p.product_id
)
SELECT sku, product_name, category_name, units, net_revenue, net_cost, profit,
       ROUND(100 * profit / NULLIF(net_revenue, 0), 2)           AS margin_pct,
       ROUND(100 * returned_units / NULLIF(units, 0), 2)         AS return_rate_pct,
       RANK() OVER (ORDER BY profit DESC)                        AS profit_rank,
       RANK() OVER (PARTITION BY category_id ORDER BY profit DESC) AS rank_in_category,
       ROUND(100 * SUM(profit) OVER (ORDER BY profit DESC) / SUM(profit) OVER (), 2) AS cumulative_profit_pct,
       CASE WHEN 100 * SUM(profit) OVER (ORDER BY profit DESC) / SUM(profit) OVER () <= 80 THEN 'A'
            WHEN 100 * SUM(profit) OVER (ORDER BY profit DESC) / SUM(profit) OVER () <= 95 THEN 'B'
            ELSE 'C' END                                         AS abc_class
FROM calc
ORDER BY profit_rank;

-- REPORT 7a: Org chart (recursive CTE view)
SELECT CONCAT(REPEAT('    ', depth), full_name) AS org_chart, job_title, depth
FROM vw_employee_hierarchy
ORDER BY sort_path;

-- REPORT 7b: Team sales rollup: each manager sees their whole team (recursive CTE)
WITH RECURSIVE team AS (
    SELECT employee_id AS manager_id, employee_id AS member_id, 0 AS depth
    FROM employees
    UNION ALL
    SELECT t.manager_id, e.employee_id, t.depth + 1
    FROM team t
    JOIN employees e ON e.manager_id = t.member_id
),
ytd AS (
    SELECT employee_id, SUM(net_sales) AS net_sales
    FROM vw_employee_month_net
    WHERE month_start >= '2026-01-01' AND month_start <= '2026-11-01'
    GROUP BY employee_id
)
SELECT m.full_name AS manager, m.job_title,
       COUNT(CASE WHEN t.depth > 0 THEN 1 END)  AS people_in_team,
       COALESCE(SUM(y.net_sales), 0)            AS team_net_sales_2026
FROM team t
JOIN employees m ON m.employee_id = t.manager_id
LEFT JOIN ytd y  ON y.employee_id = t.member_id
WHERE m.job_title <> 'Sales Executive'
GROUP BY m.employee_id, m.full_name, m.job_title
ORDER BY team_net_sales_2026 DESC;

-- REPORT 7c: Region rollup: country > zone > state (recursive CTE)
WITH RECURSIVE reg AS (
    SELECT region_id AS ancestor_id, region_id AS descendant_id FROM regions
    UNION ALL
    SELECT r.ancestor_id, c.region_id
    FROM reg r
    JOIN regions c ON c.parent_region_id = r.descendant_id
),
branch_net AS (
    SELECT b.region_id, SUM(s.net_sales) AS net_sales, SUM(s.orders_count) AS orders
    FROM monthly_branch_summary s
    JOIN branches b ON b.branch_id = s.branch_id
    WHERE s.month_start >= '2026-01-01' AND s.month_start <= '2026-11-01'
    GROUP BY b.region_id
)
SELECT a.region_level, a.region_name,
       COALESCE(SUM(bn.net_sales), 0) AS net_sales_2026,
       COALESCE(SUM(bn.orders), 0)    AS orders_2026
FROM reg
JOIN regions a ON a.region_id = reg.ancestor_id
LEFT JOIN branch_net bn ON bn.region_id = reg.descendant_id
GROUP BY a.region_id, a.region_level, a.region_name
ORDER BY FIELD(a.region_level, 'Country', 'Zone', 'State'), net_sales_2026 DESC;

-- REPORT 7d: Sales by top-level category including all sub-categories (recursive view)
SELECT cp.root_name AS top_category,
       COUNT(DISTINCT f.sale_id)  AS orders,
       SUM(f.quantity)            AS units,
       SUM(f.line_total)          AS gross_sales,
       SUM(f.margin)              AS gross_margin,
       ROUND(100 * SUM(f.margin) / SUM(f.line_total), 2) AS margin_pct
FROM vw_sales_fact f
JOIN vw_category_path cp ON cp.category_id = f.category_id
GROUP BY cp.root_category_id, cp.root_name
ORDER BY gross_sales DESC;

-- REPORT 8a: Year-over-year by month and branch (self join on the summary table)
SELECT b.branch_code,
       DATE_FORMAT(cur.month_start, '%b') AS month,
       prev.net_sales AS net_2025,
       cur.net_sales  AS net_2026,
       ROUND(100 * (cur.net_sales - prev.net_sales) / NULLIF(prev.net_sales, 0), 2) AS yoy_growth_pct
FROM monthly_branch_summary cur
JOIN branches b ON b.branch_id = cur.branch_id
LEFT JOIN monthly_branch_summary prev
       ON prev.branch_id = cur.branch_id
      AND prev.month_start = DATE_SUB(cur.month_start, INTERVAL 1 YEAR)
WHERE cur.month_start >= '2026-07-01' AND cur.month_start <= '2026-11-01'
ORDER BY b.branch_code, cur.month_start;

-- REPORT 8b: Year-over-year by category (window LAG over year)
WITH cat_year AS (
    SELECT category_name, YEAR(sale_date) AS yr,
           SUM(line_total) AS gross_sales
    FROM vw_sales_fact
    WHERE sale_date <= '2025-11-30' OR sale_date >= '2026-01-01'
    GROUP BY category_name, YEAR(sale_date)
)
SELECT category_name, yr, gross_sales,
       LAG(gross_sales) OVER (PARTITION BY category_name ORDER BY yr) AS previous_year,
       ROUND(100 * (gross_sales - LAG(gross_sales) OVER (PARTITION BY category_name ORDER BY yr))
                 / NULLIF(LAG(gross_sales) OVER (PARTITION BY category_name ORDER BY yr), 0), 2) AS yoy_growth_pct
FROM cat_year
ORDER BY category_name, yr;

-- REPORT 9: Commission summary for 2026 (closed months)
SELECT e.full_name AS salesperson, b.branch_code,
       COUNT(*)                            AS months_paid,
       SUM(c.net_sales)                    AS net_sales,
       ROUND(AVG(c.achievement_pct), 1)    AS avg_achievement_pct,
       SUM(c.commission_amount)            AS commission_total,
       RANK() OVER (ORDER BY SUM(c.commission_amount) DESC) AS commission_rank
FROM commissions c
JOIN employees e ON e.employee_id = c.employee_id
JOIN branches  b ON b.branch_id   = e.branch_id
WHERE c.commission_month >= '2026-01-01' AND c.commission_month <= '2026-10-01'
GROUP BY e.employee_id, e.full_name, b.branch_code
ORDER BY commission_rank;


/* ---------------------------------------------------------------------
   8. QUERY OPTIMIZATION: read the EXPLAIN output (type, key, rows, Extra)
   --------------------------------------------------------------------- */

-- 8.1 A function on the column blocks index use. Compare the two plans.
EXPLAIN SELECT COUNT(*), SUM(total_amount) FROM sales WHERE YEAR(sale_date) = 2026;
EXPLAIN SELECT COUNT(*), SUM(total_amount) FROM sales
WHERE sale_date >= '2026-01-01' AND sale_date < '2027-01-01';

-- 8.2 Add an index for company-wide date ranges, then compare again
CREATE INDEX idx_sales_date ON sales (sale_date);
EXPLAIN SELECT COUNT(*), SUM(total_amount) FROM sales
WHERE sale_date >= '2026-01-01' AND sale_date < '2027-01-01';

-- 8.3 A covering index: the query is answered from the index alone ("Using index")
CREATE INDEX idx_sales_cover ON sales (branch_id, sale_date, status, total_amount);
EXPLAIN SELECT branch_id, SUM(total_amount)
FROM sales
WHERE status = 'Completed' AND sale_date >= '2026-01-01' AND sale_date < '2027-01-01'
GROUP BY branch_id;

-- 8.4 The summary table answers the same question by reading 6 x 23 rows at most
EXPLAIN SELECT branch_id, SUM(net_sales)
FROM monthly_branch_summary
WHERE month_start >= '2026-01-01' AND month_start < '2027-01-01'
GROUP BY branch_id;

-- 8.5 Compare join order and row estimates for a heavier report query
EXPLAIN SELECT category_name, SUM(line_total)
FROM vw_sales_fact
WHERE sale_date >= '2026-01-01'
GROUP BY category_name;

-- 8.6 Refresh table statistics and list the indexes
ANALYZE TABLE sales, sales_items, returns;
SHOW INDEX FROM sales;
