-- CreateEnum
CREATE TYPE "sender_type" AS ENUM ('business', 'customer');

-- CreateEnum
CREATE TYPE "metric_type" AS ENUM ('sales', 'returns');

-- CreateEnum
CREATE TYPE "item_condition" AS ENUM ('new', 'open_box', 'used', 'damaged', 'doa');

-- CreateTable
CREATE TABLE "sales_platform" (
    "platform_id" SERIAL NOT NULL,
    "platform_name" TEXT NOT NULL,
    "website_url" TEXT,

    CONSTRAINT "sales_platform_pkey" PRIMARY KEY ("platform_id")
);

-- CreateTable
CREATE TABLE "business" (
    "business_id" SERIAL NOT NULL,
    "business_name" TEXT NOT NULL,
    "platform_id" INTEGER NOT NULL,

    CONSTRAINT "business_pkey" PRIMARY KEY ("business_id")
);

-- CreateTable
CREATE TABLE "customer" (
    "customer_id" SERIAL NOT NULL,
    "customer_name" TEXT NOT NULL,
    "email" TEXT NOT NULL,
    "phone" TEXT,

    CONSTRAINT "customer_pkey" PRIMARY KEY ("customer_id")
);

-- CreateTable
CREATE TABLE "category" (
    "category_id" SERIAL NOT NULL,
    "category_name" TEXT NOT NULL,

    CONSTRAINT "category_pkey" PRIMARY KEY ("category_id")
);

-- CreateTable
CREATE TABLE "product_type" (
    "type_id" SERIAL NOT NULL,
    "type_name" TEXT NOT NULL,

    CONSTRAINT "product_type_pkey" PRIMARY KEY ("type_id")
);

-- CreateTable
CREATE TABLE "product" (
    "product_id" SERIAL NOT NULL,
    "product_name" TEXT NOT NULL,
    "description" TEXT,
    "price" DECIMAL(12,2) NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "business_id" INTEGER NOT NULL,
    "category_id" INTEGER NOT NULL,
    "type_id" INTEGER NOT NULL,

    CONSTRAINT "product_pkey" PRIMARY KEY ("product_id")
);

-- CreateTable
CREATE TABLE "inventory" (
    "inventory_id" SERIAL NOT NULL,
    "sku" TEXT NOT NULL,
    "serial_number" TEXT,
    "condition" "item_condition" NOT NULL DEFAULT 'new',
    "quantity_on_hand" INTEGER NOT NULL DEFAULT 0,
    "avg_cost_of_goods" DECIMAL(12,2) NOT NULL,
    "msrp" DECIMAL(12,2) NOT NULL,
    "current_market_price" DECIMAL(12,2) NOT NULL,
    "last_updated" TIMESTAMPTZ(6) NOT NULL,
    "business_id" INTEGER NOT NULL,
    "product_id" INTEGER NOT NULL,

    CONSTRAINT "inventory_pkey" PRIMARY KEY ("inventory_id")
);

-- CreateTable
CREATE TABLE "orders" (
    "order_id" SERIAL NOT NULL,
    "order_date" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "total_amount" DECIMAL(12,2) NOT NULL,
    "business_id" INTEGER NOT NULL,
    "customer_id" INTEGER NOT NULL,

    CONSTRAINT "orders_pkey" PRIMARY KEY ("order_id")
);

-- CreateTable
CREATE TABLE "order_product" (
    "order_id" INTEGER NOT NULL,
    "inventory_id" INTEGER NOT NULL,
    "product_id" INTEGER NOT NULL,
    "quantity" INTEGER NOT NULL,
    "unit_price" DECIMAL(12,2) NOT NULL,
    "unit_cogs" DECIMAL(12,2) NOT NULL,

    CONSTRAINT "order_product_pkey" PRIMARY KEY ("order_id","inventory_id")
);

-- CreateTable
CREATE TABLE "returns" (
    "return_id" SERIAL NOT NULL,
    "return_date" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "reason" TEXT,
    "quantity" INTEGER NOT NULL,
    "returned_condition" "item_condition" NOT NULL,
    "business_id" INTEGER NOT NULL,
    "customer_id" INTEGER NOT NULL,
    "order_id" INTEGER NOT NULL,
    "inventory_id" INTEGER NOT NULL,

    CONSTRAINT "returns_pkey" PRIMARY KEY ("return_id")
);

-- CreateTable
CREATE TABLE "metrics" (
    "metric_id" SERIAL NOT NULL,
    "metric_type" "metric_type" NOT NULL,
    "metric1_count" INTEGER NOT NULL DEFAULT 0,
    "metric2_count" INTEGER NOT NULL DEFAULT 0,
    "metric3_count" INTEGER NOT NULL DEFAULT 0,
    "last_updated" TIMESTAMPTZ(6) NOT NULL,
    "order_id" INTEGER,
    "business_id" INTEGER NOT NULL,
    "product_id" INTEGER,

    CONSTRAINT "metrics_pkey" PRIMARY KEY ("metric_id")
);

-- CreateTable
CREATE TABLE "messages" (
    "message_id" SERIAL NOT NULL,
    "message_date" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "content" TEXT NOT NULL,
    "sender_type" "sender_type" NOT NULL,
    "business_id" INTEGER NOT NULL,
    "customer_id" INTEGER NOT NULL,

    CONSTRAINT "messages_pkey" PRIMARY KEY ("message_id")
);

-- CreateIndex
CREATE INDEX "business_platform_id_idx" ON "business"("platform_id");

-- CreateIndex
CREATE UNIQUE INDEX "customer_email_key" ON "customer"("email");

-- CreateIndex
CREATE INDEX "product_business_id_idx" ON "product"("business_id");

-- CreateIndex
CREATE INDEX "product_category_id_idx" ON "product"("category_id");

-- CreateIndex
CREATE INDEX "product_type_id_idx" ON "product"("type_id");

-- CreateIndex
CREATE UNIQUE INDEX "product_product_id_business_id_key" ON "product"("product_id", "business_id");

-- CreateIndex
CREATE INDEX "inventory_business_id_idx" ON "inventory"("business_id");

-- CreateIndex
CREATE INDEX "inventory_product_id_idx" ON "inventory"("product_id");

-- CreateIndex
CREATE INDEX "inventory_last_updated_idx" ON "inventory"("last_updated");

-- CreateIndex
CREATE UNIQUE INDEX "inventory_business_id_sku_key" ON "inventory"("business_id", "sku");

-- CreateIndex
CREATE UNIQUE INDEX "inventory_inventory_id_product_id_key" ON "inventory"("inventory_id", "product_id");

-- CreateIndex
CREATE INDEX "orders_business_id_idx" ON "orders"("business_id");

-- CreateIndex
CREATE INDEX "orders_customer_id_idx" ON "orders"("customer_id");

-- CreateIndex
CREATE INDEX "orders_order_date_idx" ON "orders"("order_date");

-- CreateIndex
CREATE INDEX "orders_business_id_order_date_idx" ON "orders"("business_id", "order_date");

-- CreateIndex
CREATE INDEX "order_product_order_id_idx" ON "order_product"("order_id");

-- CreateIndex
CREATE INDEX "order_product_inventory_id_idx" ON "order_product"("inventory_id");

-- CreateIndex
CREATE INDEX "order_product_product_id_idx" ON "order_product"("product_id");

-- CreateIndex
CREATE INDEX "returns_business_id_idx" ON "returns"("business_id");

-- CreateIndex
CREATE INDEX "returns_customer_id_idx" ON "returns"("customer_id");

-- CreateIndex
CREATE INDEX "returns_order_id_idx" ON "returns"("order_id");

-- CreateIndex
CREATE INDEX "returns_inventory_id_idx" ON "returns"("inventory_id");

-- CreateIndex
CREATE INDEX "returns_return_date_idx" ON "returns"("return_date");

-- CreateIndex
CREATE INDEX "metrics_order_id_idx" ON "metrics"("order_id");

-- CreateIndex
CREATE INDEX "metrics_business_id_idx" ON "metrics"("business_id");

-- CreateIndex
CREATE INDEX "metrics_product_id_idx" ON "metrics"("product_id");

-- CreateIndex
CREATE INDEX "messages_business_id_idx" ON "messages"("business_id");

-- CreateIndex
CREATE INDEX "messages_customer_id_idx" ON "messages"("customer_id");

-- CreateIndex
CREATE INDEX "messages_message_date_idx" ON "messages"("message_date");

-- AddForeignKey
ALTER TABLE "business" ADD CONSTRAINT "business_platform_id_fkey" FOREIGN KEY ("platform_id") REFERENCES "sales_platform"("platform_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "product" ADD CONSTRAINT "product_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "business"("business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "product" ADD CONSTRAINT "product_category_id_fkey" FOREIGN KEY ("category_id") REFERENCES "category"("category_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "product" ADD CONSTRAINT "product_type_id_fkey" FOREIGN KEY ("type_id") REFERENCES "product_type"("type_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "business"("business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_product_id_business_id_fkey" FOREIGN KEY ("product_id", "business_id") REFERENCES "product"("product_id", "business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "orders" ADD CONSTRAINT "orders_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "business"("business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "orders" ADD CONSTRAINT "orders_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "customer"("customer_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "order_product" ADD CONSTRAINT "order_product_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "orders"("order_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "order_product" ADD CONSTRAINT "order_product_inventory_id_product_id_fkey" FOREIGN KEY ("inventory_id", "product_id") REFERENCES "inventory"("inventory_id", "product_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "returns" ADD CONSTRAINT "returns_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "business"("business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "returns" ADD CONSTRAINT "returns_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "customer"("customer_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "returns" ADD CONSTRAINT "returns_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "orders"("order_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "returns" ADD CONSTRAINT "returns_order_id_inventory_id_fkey" FOREIGN KEY ("order_id", "inventory_id") REFERENCES "order_product"("order_id", "inventory_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "metrics" ADD CONSTRAINT "metrics_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "orders"("order_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "metrics" ADD CONSTRAINT "metrics_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "business"("business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "metrics" ADD CONSTRAINT "metrics_product_id_fkey" FOREIGN KEY ("product_id") REFERENCES "product"("product_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "messages" ADD CONSTRAINT "messages_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "business"("business_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "messages" ADD CONSTRAINT "messages_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "customer"("customer_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- Hand-written: CHECK constraints (Plan 1.3), not expressible in Prisma schema language.
ALTER TABLE "product" ADD CONSTRAINT "product_price_check" CHECK ("price" >= 0);
ALTER TABLE "orders" ADD CONSTRAINT "orders_total_amount_check" CHECK ("total_amount" >= 0);
ALTER TABLE "order_product" ADD CONSTRAINT "order_product_quantity_check" CHECK ("quantity" > 0);
ALTER TABLE "order_product" ADD CONSTRAINT "order_product_unit_price_check" CHECK ("unit_price" >= 0);
ALTER TABLE "order_product" ADD CONSTRAINT "order_product_unit_cogs_check" CHECK ("unit_cogs" >= 0);
ALTER TABLE "returns" ADD CONSTRAINT "returns_quantity_check" CHECK ("quantity" > 0);
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_quantity_on_hand_check" CHECK ("quantity_on_hand" >= 0);
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_avg_cost_of_goods_check" CHECK ("avg_cost_of_goods" >= 0);
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_msrp_check" CHECK ("msrp" >= 0);
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_current_market_price_check" CHECK ("current_market_price" >= 0);
ALTER TABLE "inventory" ADD CONSTRAINT "inventory_serialized_quantity_check"
  CHECK ("serial_number" IS NULL OR "quantity_on_hand" IN (0, 1));

-- Hand-written: partial unique index, serial numbers are unique per business when present.
CREATE UNIQUE INDEX "uq_inventory_business_serial"
  ON "inventory" ("business_id", "serial_number") WHERE "serial_number" IS NOT NULL;
