package states.editors.content;

import backend.CameraCue;
import backend.CameraCue.CameraPoint;
import backend.CameraCue.CameraTransition;
import backend.CameraCue.CameraValues;
import backend.Song.SwagSong;
import backend.StageData;
import backend.StageData.StageFile;
import objects.Character;
import objects.Note;
import states.editors.StageEditorState.LuaPhase;

typedef CameraEditorClip =
{
	var time:Float;
	var name:String;
	var value:CameraValues;
	var layer:Int;
	var order:Int;
}

private typedef CameraPreviewNote =
{
	var time:Float;
	var end:Float;
	var animation:String;
}

class CameraEditorScene
{
	public final sprites:FlxSpriteGroup = new FlxSpriteGroup();
	public final stage:StageFile;
	public final initialCenter:CameraPoint;

	final song:SwagSong;
	final sections:Array<Float>;
	final roles = ['Player', 'Opponent', 'Girlfriend'];
	final characters:Map<String, Character> = [];
	final points:Map<String, CameraPoint> = [];
	var phases:Array<LuaPhase> = [];
	final stageProps:Map<String, FlxSprite> = [];
	final baseProps:Map<String, {x:Float, y:Float, sx:Float, sy:Float, alpha:Float}> = [];
	var lastPhase = -2;
	final notes:Map<String, Array<CameraPreviewNote>> = [];
	final focus:Array<{time:Float, tween:CameraTransition}> = [];
	final zoom:Array<{time:Float, tween:CameraTransition}> = [];

	public function new(song:SwagSong, sections:Array<Float>)
	{
		this.song = song;
		this.sections = sections;

		var name = song.stage;
		if (name == null || name.length == 0)
			name = StageData.vanillaSongStage(Paths.formatToSongPath(song.song));
		stage = StageData.getStageFile(name);

		var previousLevel = Paths.currentLevel;
		if (stage.directory != null && stage.directory.length > 0)
			Paths.setCurrentLevel(stage.directory);
		try
		{
			var gf = stage.hide_girlfriend ? null : addCharacter('Girlfriend', song.gfVersion, stage.girlfriend, stage.camera_girlfriend);
			var opp = addCharacter('Opponent', song.player2, song.player2 != null && song.player2.startsWith('gf') ? stage.girlfriend : stage.opponent,
				stage.camera_opponent);
			var player = addCharacter('Player', song.player1, stage.boyfriend, stage.camera_boyfriend);

			if (gf != null)
				gf.scrollFactor.set(0.95, 0.95);
			if (opp.curCharacter.startsWith('gf'))
				opp.scrollFactor.set(0.95, 0.95);

			var definitions = stage.objects;
			if (definitions == null || definitions.length == 0)
			{
				var lua = StageEditorState.getLuaStagePreview(name);
				definitions = lua.objects;
				phases = lua.phases;
			}
			var placed:Map<String, FlxSprite> = [];
			for (object in StageEditorState.getHardcodedObjects(name))
				addStageObject(object, null, null, null, placed);
			for (object in definitions)
				addStageObject(object, gf, opp, player, placed);
			if (gf != null && !placed.exists('gf'))
				sprites.add(gf);
			if (!placed.exists('dad'))
				sprites.add(opp);
			if (!placed.exists('boyfriend'))
				sprites.add(player);
			for (character in characters)
				character.active = false;
		}
		catch (error:Dynamic)
		{
			Paths.currentLevel = previousLevel;
			sprites.destroy();
			throw error;
		}
		Paths.currentLevel = previousLevel;

		initialCenter = sectionPoint(0);
		for (role in roles)
			notes.set(role, []);

		var directions = ['LEFT', 'DOWN', 'UP', 'RIGHT'];
		for (section in song.notes)
		{
			if (section == null || section.sectionNotes == null)
				continue;
			for (note in section.sectionNotes)
			{
				if (note == null || note[1] < 0)
					continue;
				var lane = Std.int(note[1]);
				var player = lane < directions.length;
				var rawType:Dynamic = note[3];
				var noteType:String = rawType == null ? '' : (rawType is String) ? rawType : Note.defaultNoteTypes[Std.int(rawType)];
				if (noteType == 'No Animation' || (player && noteType == 'Hurt Note'))
					continue;

				var gf = noteType == 'GF Sing' || (section.gfSection && player == section.mustHitSection);
				var role = gf ? 'Girlfriend' : player ? 'Player' : 'Opponent';
				var character = characters.get(role);
				if (character == null)
					continue;

				var time:Float = note[0];
				var hold:Float = note[2] == null ? 0 : note[2];
				if (!Math.isFinite(hold) || hold < 0)
					hold = 0;
				var alt = noteType == 'Alt Animation' || (!player && section.altAnim);
				var animation = 'sing' + directions[lane % directions.length] + (alt ? '-alt' : '');
				var singDuration = Math.isFinite(character.singDuration) && character.singDuration > 0 ? character.singDuration : 4;
				var end = time + hold + CameraCue.stepLength(song.bpm, time + hold) * singDuration * 1.1;
				notes.get(role).push({time: time, end: end, animation: animation});
			}
		}
		for (list in notes)
			haxe.ds.ArraySort.sort(list, (a, b) -> compareTime(a.time, b.time));
	}

	function addStageObject(object:Dynamic, gf:Character, opp:Character, player:Character, placed:Map<String, FlxSprite>)
	{
		if (object == null || object.type == 'video')
			return;
		try
		{
			var added = StageData.addObjectsToState([object], gf, opp, player, sprites);
			for (name => sprite in added)
			{
				placed.set(name, sprite);
				if (!StageData.reservedNames.contains(name))
				{
					stageProps.set(name, sprite);
					baseProps.set(name, {x: sprite.x, y: sprite.y, sx: sprite.scale.x, sy: sprite.scale.y, alpha: sprite.alpha});
				}
			}
		}
		catch (error:Dynamic)
		{
			FlxG.log.warn('Camera Editor could not preview stage object ${object.name}: $error');
		}
	}

	function addCharacter(role:String, id:String, position:Array<Dynamic>, offset:Array<Float>):Character
	{
		var fallback = role == 'Player' ? 'bf' : role == 'Opponent' ? 'dad' : 'gf';
		var char = new Character(position[0], position[1], id == null || id == '' ? fallback : id, role == 'Player');
		char.x += char.positionArray[0];
		char.y += char.positionArray[1];
		char.animPaused = true;
		characters.set(role, char);
		points.set(role, CameraCue.focus(char, role, offset));
		return char;
	}

	function sectionPoint(index:Int):CameraPoint
	{
		var section = song.notes[index];
		if (section == null)
			return points.get('Player');
		if (section.gfSection && points.exists('Girlfriend'))
			return points.get('Girlfriend');
		return points.get(section.mustHitSection ? 'Player' : 'Opponent');
	}

	public function rebuild(clips:Array<CameraEditorClip>, legacy:Array<CameraEditorClip>)
	{
		focus.resize(0);
		zoom.resize(0);
		var section = 0;
		var locked = false;
		var all = clips.concat(legacy);
		haxe.ds.ArraySort.sort(all, (a, b) -> a.time == b.time ? a.order - b.order : compareTime(a.time, b.time));

		for (clip in all)
		{
			while (section + 1 < song.notes.length && section + 1 < sections.length && sections[section + 1] <= clip.time)
			{
				section++;
				if (!locked)
					addFocus(sections[section], sectionPoint(section), CameraCue.defaults(CameraCue.FOCUS));
			}
			var value = clip.value;
			if (clip.name == CameraCue.ZOOM)
			{
				var end = value.zoom * (value.mode == 'Stage' ? stage.defaultZoom : 1);
				var from = zoomAt(clip.time);
				zoom.push({time: clip.time, tween: new CameraTransition(clip.time, {x: from, y: 0}, {x: end, y: 0}, value,
					CameraCue.stepLength(song.bpm, clip.time))});
				continue;
			}
			if (value.target == 'Section')
			{
				locked = false;
				if (clip.name == CameraCue.FOCUS)
					addFocus(clip.time, sectionPoint(section), CameraCue.defaults(CameraCue.FOCUS));
				continue;
			}

			var point = value.target == 'Position' ? {x: 0.0, y: 0.0} : points.get(value.target);
			if (point != null)
			{
				locked = true;
				addFocus(clip.time, {x: point.x + value.x, y: point.y + value.y}, value);
			}
		}
		if (!locked)
			while (++section < song.notes.length && section < sections.length)
				addFocus(sections[section], sectionPoint(section), CameraCue.defaults(CameraCue.FOCUS));
	}

	function addFocus(time:Float, target:CameraPoint, values:CameraValues)
		focus.push({time: time, tween: new CameraTransition(time, focusAt(time), target, values, CameraCue.stepLength(song.bpm, time), stage.camera_speed ?? 1)});

	public function focusAt(time:Float):CameraPoint
	{
		var index = indexAt(focus, time);
		return index < 0 ? initialCenter : focus[index].tween.sample(time);
	}

	public function zoomAt(time:Float):Float
	{
		var index = indexAt(zoom, time);
		return index < 0 ? stage.defaultZoom : Math.max(0.01, zoom[index].tween.sample(time).x);
	}

	public function poseAt(time:Float)
	{
		for (role => character in characters)
		{
			var list = notes.get(role);
			var index = indexAt(list, time);
			if (index >= 0 && time < list[index].end)
			{
				var note = list[index];
				var animation = note.animation;
				if (!character.hasAnimation(animation))
					animation = animation.replace('-alt', '');
				if (character.hasAnimation(animation))
				{
					pose(character, animation, time - note.time);
					continue;
				}
			}
			var beatsPerDance = Std.int(Math.max(1, character.danceEveryNumBeats));
			var dance = Math.floor(Conductor.getBeat(time) / beatsPerDance);
			var idleStart = Conductor.beatToSeconds(dance * beatsPerDance);
			if (index >= 0 && time >= list[index].end)
				idleStart = Math.max(idleStart, list[index].end);
			var idle = character.danceIdle ? (dance % 2 == 0 ? 'danceLeft' : 'danceRight') : 'idle';
			idle += character.idleSuffix;
			if (character.hasAnimation(idle))
				pose(character, idle, Math.max(0, time - idleStart));
		}
		applyStagePhase(Conductor.getStep(time));
	}

	function pose(character:Character, name:String, elapsedMs:Float)
	{
		if (character.getAnimationName() != name || character.isAnimationNull())
		{
			character.playAnim(name, true);
			character.animPaused = true;
		}
		if (character.isAnimationNull())
			return;

		// The playhead is the only clock. Sample the atlas instead of replaying the animation each update.
		if (character.isCurrentAnimationAnimateAtlas())
		{
			var atlas = character.atlas.anim;
			for (info in character.animationsArray)
			{
				if (info.anim == name && atlas.length > 0)
				{
					var frame = frameAt(elapsedMs, info.fps, atlas.length, info.loop);
					if (atlas.curFrame != frame)
						atlas.curFrame = frame;
					break;
				}
			}
		}
		else
		{
			var animation = character.animation.curAnim;
			if (animation.numFrames > 0)
			{
				var frame = frameAt(elapsedMs, animation.frameRate, animation.numFrames, animation.looped);
				if (animation.curFrame != frame)
					animation.curFrame = frame;
			}
		}
	}

	static function frameAt(elapsedMs:Float, fps:Float, count:Int, loop:Bool):Int
	{
		var frame = Math.floor(elapsedMs * fps / 1000);
		return loop ? frame % count : Std.int(Math.min(frame, count - 1));
	}

	function applyStagePhase(step:Float)
	{
		if (phases.length == 0)
			return;
		var phase = phases.length - 1;
		while (phase >= 0 && phases[phase].step > step)
			phase--;
		if (phase == lastPhase)
			return;
		lastPhase = phase;
		for (name => sprite in stageProps)
		{
			var base = baseProps.get(name);
			sprite.setPosition(base.x, base.y);
			sprite.scale.set(base.sx, base.sy);
			sprite.alpha = base.alpha;
		}
		for (index in 0...(phase + 1))
		{
			for (name => change in phases[index].changes)
			{
				var sprite = stageProps.get(name);
				if (sprite == null)
					continue;
				if (change.x != null) sprite.x = change.x;
				if (change.y != null) sprite.y = change.y;
				if (change.sx != null) sprite.scale.x = change.sx;
				if (change.sy != null) sprite.scale.y = change.sy;
				if (change.alpha != null) sprite.alpha = change.alpha;
			}
		}
	}

	static function indexAt<T:{time:Float}>(items:Array<T>, time:Float):Int
	{
		var lo = 0;
		var hi = items.length;
		while (lo < hi)
		{
			var mid = (lo + hi) >> 1;
			if (items[mid].time <= time)
				lo = mid + 1;
			else
				hi = mid;
		}
		return lo - 1;
	}

	public static function compareTime(a:Float, b:Float):Int
		return a < b ? -1 : a > b ? 1 : 0;
}
