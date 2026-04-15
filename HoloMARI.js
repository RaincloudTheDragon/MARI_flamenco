// SPDX-License-Identifier: GPL-3.0-or-later
//
// Manager lists this as job type id = file stem with "_" -> "-": HoloMARI.js -> "HoloMARI" (Flamenco filenameToJobType). Install: https://flamenco.blender.org/third-party-jobs/
// Sister job type to HP Park's HoloMARI Multi-Instance MARI flow (see HoloMARI_MultiRender.py).
// MARI camera jobs are JSON {"jobs":[{"cam_name":"MARI_CAMERA_H0_V0","H":0,"V":0}, ...]} matching
// bpy.ops.mari.render_one / render.multi_gpu_mari. Optional per-job "frame" for ANIM image sequences.

const JOB_TYPE = {
  label: 'HoloMARI (MARI render_one)',
  description:
    'MARI Advanced render_one batches (export .mari3d prep + per-camera jobs). Optional Cycles OPTIX+GPU setup (off by default).',
  settings: [
    {
      key: 'mari_jobs_json',
      type: 'string',
      required: true,
      eval:
        "__import__('json').dumps({'jobs':[{'cam_name':o.name,'H':int(o['H']),'V':int(o['V'])} for o in C.scene.objects if getattr(o,'type',None)=='CAMERA' and o.name.startswith('MARI_CAMERA') and 'H' in o.keys() and 'V' in o.keys()]})",
      evalInfo: {
        showLinkButton: true,
        description:
          'Auto-collect MARI cameras (name MARI_CAMERA*, custom props H,V). Matches MARI Advanced / HoloMARI job JSON.',
      },
      visible: 'submission',
      description:
        'JSON object with a "jobs" array: {"jobs":[{"cam_name":...,"H":...,"V":...}, ...]}. Optional "frame" per job for ANIM.',
    },
    {
      key: 'mari_action',
      type: 'string',
      default: 'STILL',
      choices: ['STILL', 'ANIM'],
      visible: 'submission',
      description: 'MARI action passed to render_one / export_mari: STILL or ANIM',
    },
    {
      key: 'mari_mode',
      type: 'string',
      required: true,
      default: 'CIRCLE',
      choices: ['CIRCLE', 'FRAME'],
      eval:
        "(lambda m: 'FRAME' if str(m) == 'FRAME' else 'CIRCLE')(str(getattr(getattr(C.scene, 'mari_props', None), 'frame', 'CIRCLE') or 'CIRCLE'))",
      evalInfo: { showLinkButton: true, description: 'FRAME vs CIRCLE from scene mari_props.frame' },
      visible: 'submission',
      description: 'MARI layout mode for export_mari type=FRAME|CIRCLE',
    },
    {
      key: 'chunk_size',
      type: 'int32',
      default: 1,
      propargs: { min: 1, max: 4096 },
      visible: 'submission',
      description: 'Number of MARI render_one units (cameras/frames) per Blender task',
    },
    {
      key: 'frames',
      type: 'string',
      required: true,
      eval: "f'{C.scene.frame_start}-{C.scene.frame_end}'",
      evalInfo: { showLinkButton: true, description: 'Scene frame range (used when expanding ANIM image sequences)' },
      description: "Frame range for ANIM expansion. Examples: '47', '1-30'",
    },
    {
      key: 'frame_start',
      type: 'int32',
      eval: 'C.scene.frame_start',
      visible: 'hidden',
    },
    {
      key: 'frame_end',
      type: 'int32',
      eval: 'C.scene.frame_end',
      visible: 'hidden',
    },
    {
      key: 'frame_step',
      type: 'int32',
      eval: 'max(1, C.scene.frame_step)',
      visible: 'hidden',
    },

    {
      key: 'render_output_root',
      type: 'string',
      subtype: 'dir_path',
      required: true,
      visible: 'submission',
      description:
        'Root folder for MARI output; images go under <root>/<mari_props.render_settings_name> (name comes from the scene, not this field).',
    },
    {
      key: 'add_path_components',
      type: 'int32',
      required: true,
      default: 0,
      propargs: { min: 0, max: 32 },
      visible: 'submission',
      description: 'Number of path components of the current blend file to append under the render root',
    },
    {
      key: 'render_output_path',
      type: 'string',
      subtype: 'file_path',
      editable: false,
      eval:
        "str(Path(abspath(settings.render_output_root), last_n_dir_parts(settings.add_path_components), jobname, '{timestamp}', 'mari_job.txt'))",
      description: 'Job artifact path (mari_job.txt). MARI JPEG/output folder = render_output_root + MARI folder name.',
    },
    {
      key: 'mari_output_dir_abs',
      type: 'string',
      editable: false,
      eval:
        "str(Path(abspath(settings.render_output_root)) / str(getattr(getattr(C.scene, 'mari_props', None), 'render_settings_name', '') or '').strip())",
      visible: 'hidden',
      description: 'Absolute MARI output folder (render root + scene folder name); used by the zip step.',
    },
    {
      key: 'mari_output_zip_abs',
      type: 'string',
      editable: false,
      eval:
        "str(Path(abspath(settings.render_output_root)) / (str(getattr(getattr(C.scene, 'mari_props', None), 'render_settings_name', '') or '').strip() + '.zip'))",
      visible: 'hidden',
      description: 'Absolute path for the final .zip next to the output folder.',
    },
    {
      key: 'zip_render_output',
      type: 'bool',
      default: true,
      required: false,
      visible: 'submission',
      description:
        'After all MARI chunk tasks finish, create a .zip of the output folder (requires a worker that runs misc tasks; uses tar).',
    },

    {
      key: 'use_cycles_optix',
      label: 'Cycles: OPTIX + GPU device',
      description:
        'When enabled, sets Cycles preferences to OPTIX and scene Cycles device to GPU (same idea as cycles_optix_gpu.js).',
      type: 'bool',
      default: false,
      required: false,
      visible: 'submission',
    },
    {
      key: 'experimental_gp3',
      label: 'Experimental: GPv3',
      description: 'Experimental Flag: Grease Pencil 3',
      type: 'bool',
      required: false,
    },
    {
      key: 'experimental_new_anim',
      label: 'Experimental: Baklava',
      description: 'Experimental Flag: New Animation Data-block',
      type: 'bool',
      required: false,
    },
    {
      key: 'blender_args_before',
      label: 'Blender CLI args: Before',
      description: 'CLI arguments for Blender, placed before the .blend filename',
      type: 'string',
      required: false,
    },
    {
      key: 'blender_args_after',
      label: 'After',
      description: 'CLI arguments for Blender, placed after the .blend filename',
      type: 'string',
      required: false,
    },

    {
      key: 'blendfile',
      type: 'string',
      required: true,
      description: 'Path of the Blend file',
      visible: 'web',
    },
    {
      key: 'format',
      type: 'string',
      required: true,
      eval: 'C.scene.render.image_settings.file_format',
      visible: 'web',
    },
  ],
};

const ffmpegVideoFormats = new Set(['FFMPEG', 'AVI_RAW', 'AVI_JPEG']);

const enable_all_optix = `
import bpy

cycles_prefs = bpy.context.preferences.addons['cycles'].preferences
cycles_prefs.compute_device_type = 'OPTIX'
for dev in cycles_prefs.get_devices_for_type('OPTIX'):
    dev.use = (dev.type != 'CPU')
`;

const enable_experimental_common = `
import bpy

exp_prefs = bpy.context.preferences.experimental
`;

function compileJob(job) {
  print('HoloMARI (MARI) job submitted');
  print('job: ', job);

  const settings = job.settings;

  let jobsPayload;
  try {
    jobsPayload = JSON.parse(settings.mari_jobs_json);
  } catch (e) {
    throw 'mari_jobs_json must be valid JSON with a "jobs" array';
  }
  let jobs = jobsPayload.jobs;
  if (!jobs || !jobs.length) {
    throw 'No MARI jobs found (empty "jobs"). Add MARI_CAMERA* cameras with H,V custom properties.';
  }

  jobs = expandMariAnimJobs(settings, jobs);
  if (!jobs.length) {
    throw 'No MARI work units after ANIM expansion (check frame range and mari_action).';
  }

  const renderOutput = renderOutputPath(job);
  settings.render_output_path = renderOutput;

  const chunkSize = Math.max(1, settings.chunk_size | 0);
  const chunks = chunkArray(jobs, chunkSize);

  const blender_args_before = shellSplit(settings.blender_args_before);
  const blender_args_after = shellSplit(settings.blender_args_after);

  const mariTasks = [];
  for (let i = 0; i < chunks.length; i++) {
    const chunk = chunks[i];
    const task = author.Task(`mari-${i}`, 'blender');
    const payloadObj = {
      jobs: chunk,
      mode: (settings.mari_mode || 'CIRCLE').toUpperCase(),
      action: (settings.mari_action || 'STILL').toUpperCase(),
      render_output_root:
        settings.render_output_root != null ? String(settings.render_output_root).trim() : '',
    };
    const pyDriver = buildMariPythonDriver(payloadObj);

    const taskArgs = [];
    if (settings.use_cycles_optix) {
      taskArgs.push('--python-expr', enable_all_optix);
      taskArgs.push('--python-expr', "import bpy; bpy.context.scene.cycles.device = 'GPU'");
    }

    {
      let py_code_to_join = [enable_experimental_common];
      if (settings.experimental_gp3) {
        py_code_to_join.push('exp_prefs.use_grease_pencil_version3 = True');
      }
      if (settings.experimental_new_anim) {
        py_code_to_join.push('exp_prefs.use_animation_baklava = True');
      }
      if (py_code_to_join.length > 1) {
        taskArgs.push('--python-expr');
        taskArgs.push(py_code_to_join.join('\n'));
      }
    }

    taskArgs.push('--python-expr', pyDriver);

    const command = author.Command('blender-render', {
      exe: '{blender}',
      exeArgs: '{blenderArgs}',
      argsBefore: blender_args_before,
      blendfile: settings.blendfile,
      args: taskArgs.concat(blender_args_after),
    });
    task.addCommand(command);
    mariTasks.push(task);
    job.addTask(task);
  }

  const wantZip = settings.zip_render_output !== false && settings.zip_render_output !== 'false';
  if (wantZip && mariTasks.length) {
    const outDir = String(settings.mari_output_dir_abs || '').trim();
    const outZip = String(settings.mari_output_zip_abs || '').trim();
    if (!outDir || !outZip) {
      throw 'zip_render_output: missing mari_output_dir_abs / mari_output_zip_abs (set MARI output folder name on the scene).';
    }
    const zipTask = author.Task('mari-zip-output', 'misc');
    if (typeof zipTask.addDependency !== 'function') {
      throw 'zip_render_output requires task.addDependency() (Flamenco 3.8+). Disable zip or upgrade the Manager.';
    }
    for (let j = 0; j < mariTasks.length; j++) {
      zipTask.addDependency(mariTasks[j]);
    }
    zipTask.addCommand(buildMariZipCommand(outDir, outZip));
    job.addTask(zipTask);
  }

  cleanupJobSettings(job.settings);
}

function renderOutputPath(job) {
  let p = job.settings.render_output_path;
  if (!p) {
    throw 'no render_output_path setting!';
  }
  return p.replace(/{([^}]+)}/g, (match, group0) => {
    switch (group0) {
      case 'timestamp':
        return formatTimestampLocal(job.created);
      default:
        return match;
    }
  });
}

/** ANIM + image format: expand jobs without "frame" into one job per frame (HoloMARI MultiGPUManager behavior). */
function expandMariAnimJobs(settings, jobs) {
  const action = (settings.mari_action || 'STILL').toUpperCase();
  const isVideo = ffmpegVideoFormats.has(settings.format);
  if (action !== 'ANIM' || isVideo) {
    return jobs.map((j) => Object.assign({}, j));
  }
  const fs = settings.frame_start | 0;
  const fe = settings.frame_end | 0;
  const fst = Math.max(1, settings.frame_step | 0);
  const out = [];
  for (const j of jobs) {
    let f0 = j.frame;
    if (f0 !== undefined && f0 !== null && parseInt(f0, 10) >= 0) {
      const c = Object.assign({}, j);
      c.frame = parseInt(f0, 10);
      out.push(c);
      continue;
    }
    for (let f = fs; f <= fe; f += fst) {
      const c = Object.assign({}, j);
      c.frame = f;
      out.push(c);
    }
  }
  return out;
}

function chunkArray(arr, size) {
  const out = [];
  for (let i = 0; i < arr.length; i += size) {
    out.push(arr.slice(i, i + size));
  }
  return out;
}

/** Parent directory and last path segment (folder name); supports \\ and /. */
function splitParentBase(absPath) {
  const s = String(absPath || '').replace(/[/\\]+$/, '');
  const idx = Math.max(s.lastIndexOf('\\'), s.lastIndexOf('/'));
  if (idx < 0) {
    return { parent: '', base: s };
  }
  return { parent: s.slice(0, idx), base: s.slice(idx + 1) };
}

/**
 * Zip `outDir` to `outZip` using BSD/GNU tar (-a infers zip from .zip).
 * exec() runs without a shell; paths must be absolute.
 */
function buildMariZipCommand(outDir, outZip) {
  const { parent, base } = splitParentBase(outDir);
  if (!parent || !base) {
    throw 'zip: could not split MARI output directory into parent and folder name.';
  }
  return author.Command('exec', {
    exe: 'tar',
    args: ['-a', '-c', '-f', outZip, '-C', parent, base],
  });
}

function buildMariPythonDriver(payloadObj) {
  const jsonText = JSON.stringify(payloadObj);
  return (
    'import bpy, json, os, shutil, traceback\n' +
    'P = json.loads(' +
    JSON.stringify(jsonText) +
    ')\n' +
    "action = str(P.get('action') or 'STILL').upper()\n" +
    "mode = str(P.get('mode') or 'CIRCLE').upper()\n" +
    "export_type = 'FRAME' if mode == 'FRAME' else 'CIRCLE'\n" +
    'scn = bpy.context.scene\n' +
    "if not (hasattr(bpy.ops, 'mari') and hasattr(bpy.ops.mari, 'render_one')):\n" +
    "    raise SystemExit('MARI Advanced add-on required (bpy.ops.mari.render_one).')\n" +
    'prop = getattr(scn, "mari_props", None)\n' +
    'if not prop:\n' +
    '    raise SystemExit("Scene has no mari_props; enable MARI Advanced.")\n' +
    'root_flamenco = str(P.get("render_output_root") or "").strip()\n' +
    'name = str(getattr(prop, "render_settings_name", "") or "").strip()\n' +
    'if not name:\n' +
    '    raise SystemExit("MARI render_settings_name is empty; set the output folder name in MARI.")\n' +
    'if root_flamenco:\n' +
    '    try:\n' +
    '        prop.render_settings_filepath = root_flamenco\n' +
    '    except Exception as e:\n' +
    '        raise SystemExit("Could not set MARI render_settings_filepath: %s" % (e,))\n' +
    '    base = bpy.path.abspath(bpy.path.native_pathsep(root_flamenco))\n' +
    'else:\n' +
    '    base = bpy.path.abspath(getattr(prop, "render_settings_filepath", "") or "")\n' +
    'if not base:\n' +
    '    raise SystemExit("No output root: set render_output_root in Flamenco or MARI render path on the scene.")\n' +
    'target_dir = os.path.join(base, name)\n' +
    'try:\n' +
    '    if getattr(scn.render, "use_overwrite", False) and target_dir and os.path.isdir(target_dir):\n' +
    '        shutil.rmtree(target_dir, ignore_errors=True)\n' +
    '    if target_dir:\n' +
    '        os.makedirs(target_dir, exist_ok=True)\n' +
    'except Exception as e:\n' +
    '    raise SystemExit("MARI output folder prep failed: %s" % (e,))\n' +
    'try:\n' +
    '    bpy.ops.mari.export_mari(action="RENDER", type=export_type, format=action)\n' +
    'except Exception as e:\n' +
    '    raise SystemExit("bpy.ops.mari.export_mari failed: %s" % (e,))\n' +
    'try:\n' +
    "    prop.frame = 'FRAME' if mode == 'FRAME' else 'CIRCLE'\n" +
    'except Exception:\n' +
    '    pass\n' +
    'for job in P.get("jobs") or []:\n' +
    '    cam_name = job.get("cam_name")\n' +
    '    fr = int(job.get("frame", -1))\n' +
    '    try:\n' +
    '        bpy.ops.mari.render_one(camera_name=cam_name, action=action, frame=fr)\n' +
    '    except Exception:\n' +
    '        traceback.print_exc()\n' +
    '        raise\n'
  );
}

function cleanupJobSettings(settings) {
  const settings_to_check = [
    'blender_args_before',
    'blender_args_after',
    'experimental_gp3',
    'experimental_new_anim',
    'use_cycles_optix',
    'zip_render_output',
  ];
  for (let setting_name of settings_to_check) {
    if (!settings[setting_name]) delete settings[setting_name];
  }
}
