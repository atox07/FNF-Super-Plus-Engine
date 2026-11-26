package backend;

import haxe.Json;
import objects.Character;

typedef CameraValues =
{
	var target:String;
	var x:Float;
	var y:Float;
	var zoom:Float;
	var mode:String;
	var duration:Float;
	var ease:String;
	var direction:String;
}

typedef CameraPoint = {var x:Float; var y:Float;}

class CameraCue
{
	public static inline var FOCUS = 'SPE Focus Camera';
	public static inline var ZOOM = 'SPE Zoom Camera';
	public static final targets = ['Player', 'Opponent', 'Girlfriend', 'Position', 'Section'];
	public static final eases = ['instant', 'classic', 'linear', 'sine', 'quad', 'cube', 'quart', 'quint', 'expo', 'smoothStep', 'smootherStep', 'elastic', 'back', 'bounce', 'circ'];
	public static final directions = ['In', 'Out', 'InOut'];
	public static final modes = ['Absolute', 'Stage'];
	static final easeFunctions:Map<String, Array<Float->Float>> = [
		'sine' => [FlxEase.sineIn, FlxEase.sineOut, FlxEase.sineInOut],
		'quad' => [FlxEase.quadIn, FlxEase.quadOut, FlxEase.quadInOut],
		'cube' => [FlxEase.cubeIn, FlxEase.cubeOut, FlxEase.cubeInOut],
		'quart' => [FlxEase.quartIn, FlxEase.quartOut, FlxEase.quartInOut],
		'quint' => [FlxEase.quintIn, FlxEase.quintOut, FlxEase.quintInOut],
		'expo' => [FlxEase.expoIn, FlxEase.expoOut, FlxEase.expoInOut],
		'smoothStep' => [FlxEase.smoothStepIn, FlxEase.smoothStepOut, FlxEase.smoothStepInOut],
		'smootherStep' => [FlxEase.smootherStepIn, FlxEase.smootherStepOut, FlxEase.smootherStepInOut],
		'elastic' => [FlxEase.elasticIn, FlxEase.elasticOut, FlxEase.elasticInOut],
		'back' => [FlxEase.backIn, FlxEase.backOut, FlxEase.backInOut],
		'bounce' => [FlxEase.bounceIn, FlxEase.bounceOut, FlxEase.bounceInOut],
		'circ' => [FlxEase.circIn, FlxEase.circOut, FlxEase.circInOut]
	];

	public static function title(name:String):String
		return name == FOCUS ? 'Focus Camera' : 'Zoom Camera';

	public static function defaults(name:String):CameraValues
		return {target: 'Player', x: 0, y: 0, zoom: 1, mode: 'Absolute', duration: 4, ease: name == FOCUS ? 'classic' : 'linear', direction: 'InOut'};

	public static function read(name:String, text:String):CameraValues
	{
		var values = defaults(name);
		var raw:Dynamic = null;
		try
		{
			raw = Json.parse(text);
		}
		catch (_:Dynamic)
		{
			return values;
		}
		if (raw == null || Type.typeof(raw) != TObject)
			return values;

		values.target = choice(raw.target, targets, values.target);
		values.x = number(raw.x, values.x);
		values.y = number(raw.y, values.y);
		values.zoom = Math.max(0.01, number(raw.zoom, values.zoom));
		values.mode = choice(raw.mode, modes, values.mode);
		values.duration = Math.max(0, number(raw.duration, values.duration));
		values.ease = choice(raw.ease, eases, values.ease);
		if (name == ZOOM && values.ease == 'classic')
			values.ease = 'linear';
		values.direction = choice(raw.direction, directions, values.direction);
		return values;
	}

	static function choice(value:Dynamic, options:Array<String>, fallback:String):String
		return (value is String) && options.contains(value) ? value : fallback;

	static function number(value:Dynamic, fallback:Float):Float
	{
		var parsed = Std.parseFloat(Std.string(value));
		return Math.isFinite(parsed) ? parsed : fallback;
	}

	public static function focus(character:Character, role:String, offset:Array<Float>):CameraPoint
	{
		if (character == null)
			return null;

		var midpoint = character.getMidpoint();
		var point:CameraPoint = {
			x: midpoint.x + offset[0],
			y: midpoint.y + offset[1] + character.cameraPosition[1]
		};
		midpoint.put();

		switch (role)
		{
			case 'Player':
				point.x -= 100 + character.cameraPosition[0];
				point.y -= 100;
			case 'Opponent':
				point.x += 150 + character.cameraPosition[0];
				point.y -= 100;
			default:
				point.x += character.cameraPosition[0];
		}
		return point;
	}

	public static function stepLength(baseBpm:Float, time:Float):Float
	{
		var length = Conductor.calculateCrochet(baseBpm) / 4;
		for (change in Conductor.bpmChangeMap)
		{
			if (change.songTime > time)
				break;
			length = change.stepCrochet;
		}
		return length;
	}

	public static function durationMs(values:CameraValues, stepMs:Float):Float
		return values.ease == 'instant' || values.ease == 'classic' ? 0 : values.duration * stepMs;

	public static function easing(values:CameraValues):Float->Float
	{
		var list = easeFunctions.get(values.ease);
		var index = directions.indexOf(values.direction);
		return list == null || index < 0 ? FlxEase.linear : list[index];
	}
}

class CameraTransition
{
	final start:Float;
	final duration:Float;
	final classic:Bool;
	final speed:Float;
	final ease:Float->Float;
	final from:CameraPoint;
	final to:CameraPoint;

	public function new(time:Float, from:CameraPoint, to:CameraPoint, values:CameraValues, stepMs:Float, ?speed:Float = 1)
	{
		start = time;
		duration = CameraCue.durationMs(values, stepMs);
		classic = values.ease == 'classic';
		this.speed = speed;
		ease = CameraCue.easing(values);
		this.from = from;
		this.to = to;
	}

	public function complete(time:Float):Bool
		return !classic && time >= start + duration;

	public function sample(time:Float):CameraPoint
	{
		var delta = Math.max(0, time - start);
		var ratio = classic ? 1 - Math.exp(-delta * 0.0024 * Math.max(0, speed))
			: duration == 0 ? 1 : ease(Math.min(delta / duration, 1));
		return {x: FlxMath.lerp(from.x, to.x, ratio), y: FlxMath.lerp(from.y, to.y, ratio)};
	}
}
