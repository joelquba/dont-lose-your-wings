-- ============================================================================
-- Don't Lose Your Wings (DLYW) - Esquema completo (Supabase / PostgreSQL)
-- ============================================================================

-- Extensiones necesarias
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Perfiles de usuario (vinculados a auth.users de Supabase Auth)
CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  nom text,
  email text UNIQUE,
  rol text NOT NULL DEFAULT 'usuari',
  creat_el timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT profiles_rol_check CHECK (rol IN ('usuari', 'admin'))
);

-- 2. Viajes (RF-04 a RF-07, R-1)
CREATE TABLE IF NOT EXISTS public.viatges (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  usuari_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  titol text NOT NULL,
  destinacio text NOT NULL,
  data_inicial date NOT NULL,
  data_final date NOT NULL,
  creat_el timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_dates_viatge CHECK (data_final >= data_inicial),
  CONSTRAINT chk_titol_len CHECK (char_length(btrim(titol)) BETWEEN 1 AND 150),
  CONSTRAINT chk_destinacio_len CHECK (char_length(btrim(destinacio)) BETWEEN 1 AND 150)
);

-- 3. Alojamientos (RF-09, RF-11, R-2)
CREATE TABLE IF NOT EXISTS public.allotjaments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  viatge_id uuid NOT NULL REFERENCES public.viatges(id) ON DELETE CASCADE,
  nom text NOT NULL,
  adreca text NOT NULL,
  data_entrada date NOT NULL,
  data_sortida date NOT NULL,
  preu numeric(10, 2) NOT NULL DEFAULT 0,
  creat_el timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT allotjaments_preu_check CHECK (preu >= 0),
  CONSTRAINT chk_dates_allotjament CHECK (data_sortida > data_entrada),
  CONSTRAINT chk_allotjament_nom_len CHECK (char_length(btrim(nom)) BETWEEN 1 AND 150),
  CONSTRAINT chk_allotjament_adreca_len CHECK (char_length(btrim(adreca)) BETWEEN 1 AND 250)
);

-- 4. Lugares por visitar (RF-10, RF-12)
CREATE TABLE IF NOT EXISTS public.llocs_visitar (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  viatge_id uuid NOT NULL REFERENCES public.viatges(id) ON DELETE CASCADE,
  nom_lloc text NOT NULL,
  categoria text NOT NULL DEFAULT 'Altres',
  notes text,
  creat_el timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT llocs_visitar_categoria_check CHECK (
    categoria IN ('Cultura', 'Gastronomia', 'Natura', 'Oci', 'Altres')
  ),
  CONSTRAINT chk_lloc_nom_len CHECK (char_length(btrim(nom_lloc)) BETWEEN 1 AND 150)
);

-- Índices para consultas y joins habituales
CREATE INDEX IF NOT EXISTS idx_viatges_usuari_id ON public.viatges(usuari_id);
CREATE INDEX IF NOT EXISTS idx_viatges_data_inicial ON public.viatges(data_inicial);
CREATE INDEX IF NOT EXISTS idx_allotjaments_viatge_id ON public.allotjaments(viatge_id);
CREATE INDEX IF NOT EXISTS idx_llocs_visitar_viatge_id ON public.llocs_visitar(viatge_id);
CREATE INDEX IF NOT EXISTS idx_llocs_visitar_categoria ON public.llocs_visitar(categoria);

-- Función auxiliar para comprobar rol admin sin recursión en RLS
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND rol = 'admin'
  );
$$;

-- Trigger opcional: crear fila en profiles al registrar un usuario en auth.users
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, nom, email, rol)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    NEW.email,
    'usuari'
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- Activar Row Level Security (RLS)
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.viatges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.allotjaments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.llocs_visitar ENABLE ROW LEVEL SECURITY;

-- Políticas RLS: profiles (R-6)
DROP POLICY IF EXISTS "Usuaris veuen el seu perfil o admin veu tots" ON public.profiles;
CREATE POLICY "Usuaris veuen el seu perfil o admin veu tots"
  ON public.profiles
  FOR SELECT
  USING (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Usuaris editen el seu perfil" ON public.profiles;
CREATE POLICY "Usuaris editen el seu perfil"
  ON public.profiles
  FOR UPDATE
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "Només admin pot eliminar usuaris" ON public.profiles;
CREATE POLICY "Només admin pot eliminar usuaris"
  ON public.profiles
  FOR DELETE
  USING (public.is_admin() AND auth.uid() <> id);

-- Políticas RLS: viatges (R-1)
DROP POLICY IF EXISTS "Gestió pròpia de viatges" ON public.viatges;
CREATE POLICY "Gestió pròpia de viatges"
  ON public.viatges
  FOR ALL
  USING (auth.uid() = usuari_id)
  WITH CHECK (auth.uid() = usuari_id);

-- Políticas RLS: allotjaments (R-1)
DROP POLICY IF EXISTS "Gestió pròpia d'allotjaments" ON public.allotjaments;
CREATE POLICY "Gestió pròpia d'allotjaments"
  ON public.allotjaments
  FOR ALL
  USING (
    EXISTS (
      SELECT 1
      FROM public.viatges v
      WHERE v.id = allotjaments.viatge_id
        AND v.usuari_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM public.viatges v
      WHERE v.id = allotjaments.viatge_id
        AND v.usuari_id = auth.uid()
    )
  );

-- Políticas RLS: llocs_visitar (R-1)
DROP POLICY IF EXISTS "Gestió pròpia de llocs" ON public.llocs_visitar;
CREATE POLICY "Gestió pròpia de llocs"
  ON public.llocs_visitar
  FOR ALL
  USING (
    EXISTS (
      SELECT 1
      FROM public.viatges v
      WHERE v.id = llocs_visitar.viatge_id
        AND v.usuari_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM public.viatges v
      WHERE v.id = llocs_visitar.viatge_id
        AND v.usuari_id = auth.uid()
    )
  );
