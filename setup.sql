-- =============================================
-- PAINEL ESTOQUE - Setup do banco de dados
-- Execute este SQL no Supabase SQL Editor
-- =============================================

-- 1. Tabela de clientes (além do auth do Supabase)
create table if not exists public.clientes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete cascade,
  nome text not null,
  email text not null,
  margem_operacional numeric(5,2) default 8.00,
  margem_lucro numeric(5,2) default 10.00,
  margem_imposto numeric(5,2) default 10.00,
  ativo boolean default true,
  criado_em timestamptz default now()
);

-- 2. Tabela de produtos monofásicos (referência)
create table if not exists public.monofasicos (
  id uuid primary key default gen_random_uuid(),
  referencia text not null unique,
  atualizado_em timestamptz default now()
);

-- 3. Tabela de estoque (dados brutos, só admin vê)
create table if not exists public.estoque (
  id uuid primary key default gen_random_uuid(),
  referencia text not null,
  descricao text,
  quantidade numeric(10,2) default 0,
  custo numeric(10,2) default 0,
  monofasico boolean default false,
  atualizado_em timestamptz default now()
);

-- 4. Tabela de preços por cliente (o que o cliente vê)
create table if not exists public.precos_cliente (
  id uuid primary key default gen_random_uuid(),
  cliente_id uuid references public.clientes(id) on delete cascade,
  referencia text not null,
  descricao text,
  quantidade numeric(10,2) default 0,
  preco_final numeric(10,2) default 0,
  monofasico boolean default false,
  atualizado_em timestamptz default now(),
  unique(cliente_id, referencia)
);

-- =============================================
-- SEGURANÇA: Row Level Security (RLS)
-- =============================================

alter table public.clientes enable row level security;
alter table public.monofasicos enable row level security;
alter table public.estoque enable row level security;
alter table public.precos_cliente enable row level security;

-- Clientes só veem seus próprios dados
create policy "cliente_ve_proprio" on public.clientes
  for select using (auth.uid() = user_id);

-- Preços: cliente só vê os seus
create policy "cliente_ve_preco" on public.precos_cliente
  for select using (
    cliente_id in (
      select id from public.clientes where user_id = auth.uid()
    )
  );

-- Estoque: ninguém acessa diretamente (só via admin com service_role)
-- Monofásicos: ninguém acessa diretamente
-- (admin usa service_role key que bypassa RLS)

-- =============================================
-- FUNÇÃO: Recalcular preços de um cliente
-- =============================================
create or replace function recalcular_precos_cliente(p_cliente_id uuid)
returns void as $$
declare
  v_op numeric;
  v_mg numeric;
  v_imp numeric;
begin
  select margem_operacional, margem_lucro, margem_imposto
  into v_op, v_mg, v_imp
  from public.clientes where id = p_cliente_id;

  -- Apaga preços antigos
  delete from public.precos_cliente where cliente_id = p_cliente_id;

  -- Recalcula e insere
  insert into public.precos_cliente (cliente_id, referencia, descricao, quantidade, preco_final, monofasico)
  select
    p_cliente_id,
    e.referencia,
    e.descricao,
    e.quantidade,
    case
      when e.monofasico then
        e.custo / (1 - v_op/100) / (1 - v_mg/100)
      else
        e.custo / (1 - v_op/100) / (1 - v_mg/100) / (1 - v_imp/100)
    end as preco_final,
    e.monofasico
  from public.estoque e
  where e.quantidade > 0 and e.custo > 0;
end;
$$ language plpgsql security definer;
