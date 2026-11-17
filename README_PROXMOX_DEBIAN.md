# Automatizador de Documentos Técnicos Hynet (MOP Word `.docx` + PDF `.pdf`)

Sistema web diseñado para correr en una **VM con Linux Debian en Proxmox** (y también compatible con prueba inmediata en Windows). Permite seleccionar entre diferentes modelos de documentos, completar un formulario dinámico validado y descargar el documento final tanto en **Word (`.docx`)** como en **PDF (`.pdf`)**, manteniendo el **100% de la línea gráfica original** (portada azul Hynet, cuadros de texto flotantes, marca de agua, encabezados, pies de página, fuentes y tabla de contenidos).

---

## 1. Estructura del Proyecto

* [`app.py`](./app.py): Servidor backend principal en **FastAPI (Python)** para Linux Debian.
* [`doc_engine.py`](./doc_engine.py): Motor de procesamiento XML nativo de archivos OpenXML (`.docx`) y conversión a `.pdf` mediante **LibreOffice Headless** en Debian (o Word COM en Windows).
* [`catalog.json`](./catalog.json): Catálogo de modelos de documentos y definición de sus campos de formulario.
* [`templates/mop_upgrade_ha.docx`](./templates/mop_upgrade_ha.docx): Plantilla oficial **MOP Upgrade HA** convertida a partir de tu documento Word original con marcadores limpios:
  * `{{CLIENTE}}`
  * `{{CASO}}`
  * `{{ACTIVIDAD}}`
  * `{{FECHA}}`
  * `{{PROPOSITO}}`
  * `{{UBICACION}}`
  * `{{EQUIPOS_LISTA}}` *(lista dinámica con validación de mínimo 2 equipos por ser HA y botón para agregar N equipos adicionales)*
* [`static/`](./static/): Interfaz web corporativa (Selector de documentos + Formulario dinámico + Vista previa en tiempo real + Descarga Word/PDF).
* [`install_debian.sh`](./install_debian.sh): Script de instalación automática para la VM **Debian 11 / 12 en Proxmox**.
* [`ABRIR_SISTEMA_LOCAL.bat`](./ABRIR_SISTEMA_LOCAL.bat) / [`iniciar_prueba_local_windows.ps1`](./iniciar_prueba_local_windows.ps1): Servidor local sin dependencias para probar la interfaz hoy mismo desde tu PC Windows.

---

## 2. Instalación Paso a Paso en la VM de Proxmox (Linux Debian 11 / 12)

### Paso 2.1: Crear la VM en Proxmox
1. En Proxmox VE, crea una VM (o contenedor LXC) con **Debian 12 (Bookworm)** (recomendado: 2 vCPU, 2 GB o 4 GB de RAM, 16 GB de disco).
2. Inicia sesión por SSH en la VM de Debian.

### Paso 2.2: Despliegue y Actualización Automática por SCP (Recomendado)
No necesitas copiar archivos manualmente ni recordar comandos:

1. Haz doble clic en [`SUBIR_ACTUALIZACION_VM.bat`](./SUBIR_ACTUALIZACION_VM.bat) (o ejecuta `.\desplegar_actualizacion_scp.ps1` en PowerShell).
2. El sistema te pedirá únicamente **3 datos en memoria** (sin guardarlos jamás en disco ni historial):
   * **IP de la VM Debian (Proxmox)**
   * **Usuario SSH** (ej. `root` o tu usuario con `sudo`)
   * **Contraseña SSH** (oculta con `***`)
3. **¿Qué hace el script automáticamente?**
   * Calcula los hashes **SHA-256** de tus archivos locales (normalizando saltos de línea a formato Linux `LF`) y los compara contra `/opt/automatizador-docs` en la VM.
   * Si es la **primera vez**, detecta que no está instalado, sube todo el proyecto por **SCP** y ejecuta automáticamente [`install_debian.sh`](./install_debian.sh).
   * Si es una **actualización**, muestra qué archivos son `[NUEVO]`, `[MODIFICADO]` o `[SIN CAMBIOS]`, empaqueta y sube por **SCP** únicamente lo que cambió, ejecuta [`actualizar_en_debian.sh`](./actualizar_en_debian.sh) y reinicia el servicio `automatizador-docs`.
   * Al terminar, **borra de la memoria RAM** la IP, el usuario y la contraseña.

---

## 3. ¿Cómo probarlo ahora mismo en tu PC Windows?

1. Haz doble clic en [`ABRIR_SISTEMA_LOCAL.bat`](./ABRIR_SISTEMA_LOCAL.bat) (o ejecuta `.\iniciar_prueba_local_windows.ps1` en PowerShell).
2. Se abrirá automáticamente `http://localhost:8080` en tu navegador.
3. Además, ya tienes un documento real generado de prueba con 3 equipos en [`output/MOP_PRUEBA_HA_3_EQUIPOS.docx`](./output/MOP_PRUEBA_HA_3_EQUIPOS.docx) para que puedas abrirlo en Word y comprobar que la línea gráfica quedó intacta.

---

## 4. ¿Cómo agregar más modelos de documentos en el futuro?

Tienes dos formas:
1. **Desde la interfaz web**: Haz clic en el botón superior **"+ Nueva Plantilla .DOCX"** y sube un archivo Word que tenga marcadores `{{CAMPO}}`.
2. **En [`catalog.json`](./catalog.json)**: Coloca el archivo `.docx` dentro de la carpeta [`templates/`](./templates/) y agrega un bloque más en [`catalog.json`](./catalog.json) indicando los campos que deseas pedir en el formulario.
