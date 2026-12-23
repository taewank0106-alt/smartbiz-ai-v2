-- SmartBiz AI 2.0 database setup
-- Supabase Dashboard > SQL Editor > New query 에 전체를 붙여넣고 Run 하세요.
-- 이미 같은 이름의 테이블이 있는 기존 프로젝트라면 백업 후 새 테스트 프로젝트에서 실행하는 것을 권장합니다.

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80),
  price integer not null check (price >= 0),
  stock integer not null default 0 check (stock >= 0),
  low_stock_threshold integer not null default 5 check (low_stock_threshold >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete restrict,
  product_name text not null default '',
  quantity integer not null check (quantity > 0),
  unit_price integer not null default 0 check (unit_price >= 0),
  total_amount integer not null default 0 check (total_amount >= 0),
  sold_at date not null default current_date,
  created_at timestamptz not null default now()
);

create index if not exists products_user_id_idx on public.products(user_id);
create index if not exists sales_user_id_sold_at_idx on public.sales(user_id, sold_at desc);
create index if not exists sales_product_id_idx on public.sales(product_id);

alter table public.products enable row level security;
alter table public.sales enable row level security;

-- 기존 정책이 있을 경우를 고려해 같은 정책 이름을 지우고 다시 생성합니다.
drop policy if exists "products_select_own" on public.products;
drop policy if exists "products_insert_own" on public.products;
drop policy if exists "products_update_own" on public.products;
drop policy if exists "products_delete_own" on public.products;
drop policy if exists "sales_select_own" on public.sales;
drop policy if exists "sales_insert_own" on public.sales;

create policy "products_select_own"
on public.products for select to authenticated
using (user_id = (select auth.uid()));

create policy "products_insert_own"
on public.products for insert to authenticated
with check (user_id = (select auth.uid()));

create policy "products_update_own"
on public.products for update to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

create policy "products_delete_own"
on public.products for delete to authenticated
using (user_id = (select auth.uid()));

create policy "sales_select_own"
on public.sales for select to authenticated
using (user_id = (select auth.uid()));

create policy "sales_insert_own"
on public.sales for insert to authenticated
with check (user_id = (select auth.uid()));

-- 판매 기록이 들어올 때 DB가 상품 소유권과 재고를 다시 확인합니다.
-- 가격·상품명·매출액은 브라우저가 보내는 값을 믿지 않고 DB에서 계산합니다.
create or replace function public.smartbiz_register_sale()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_name text;
  v_price integer;
  v_stock integer;
begin
  if auth.uid() is null then
    raise exception '로그인이 필요합니다.';
  end if;

  select p.name, p.price, p.stock
    into v_name, v_price, v_stock
    from public.products as p
   where p.id = new.product_id
     and p.user_id = auth.uid()
   for update;

  if not found then
    raise exception '내 계정의 상품을 찾을 수 없습니다.';
  end if;

  if new.quantity is null or new.quantity < 1 then
    raise exception '판매 수량은 1 이상이어야 합니다.';
  end if;

  if v_stock < new.quantity then
    raise exception '재고가 부족합니다. 현재 재고: %개', v_stock;
  end if;

  update public.products
     set stock = stock - new.quantity
   where id = new.product_id
     and user_id = auth.uid();

  new.user_id := auth.uid();
  new.product_name := v_name;
  new.unit_price := v_price;
  new.total_amount := v_price * new.quantity;
  return new;
end;
$$;

drop trigger if exists smartbiz_sale_before_insert on public.sales;
create trigger smartbiz_sale_before_insert
before insert on public.sales
for each row execute function public.smartbiz_register_sale();

-- 브라우저에서 필요한 최소 권한만 부여합니다.
grant select, insert, update, delete on public.products to authenticated;
grant select, insert on public.sales to authenticated;
revoke all on public.products, public.sales from anon;

-- 완료 확인: 아래 두 테이블의 RLS가 true인지 Table Editor에서 확인하세요.
