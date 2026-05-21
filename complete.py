import argparse
import sys
import os
import signal
import json
import math
import time
import threading
import traceback
from typing import List

# External dependencies (still need to be installed)
import numpy as np
import paho.mqtt.client as mqtt
from coppeliasim_zmqremoteapi_client import RemoteAPIClient

# MQTT broker details — overridden by env vars when running inside Docker
MQTT_BROKER = os.environ.get("MQTT_BROKER_HOST", "localhost")
MQTT_PORT = int(os.environ.get("MQTT_BROKER_PORT", 1883))
MQTT_USER = 'arne'
MQTT_PWD = 'password'
FROM_SIM_TOPIC = "furbo/input/turtlebot"
TO_SIM_TOPIC = "furbo/output"
SIM_TIME_TOPIC = "furbo/simulation"

# ============================================================================
# COPPELIA HELPER FUNCTIONS
# ============================================================================

# Constants from the removed Coppelia class
DYNAMICS_DT_IN_SEC = 0.0050
SIMULATION_DT_IN_SEC = 0.0500

def get_time_multiplier(loop_freq_in_sec: float) -> int:
    multiplier = 10**(int(str(loop_freq_in_sec)[::-1].find('.')))
    if(multiplier < 1):
        multiplier = 1
    return multiplier

def get_time_step_in_ms(stepcounter: int, desiredstepsizeInMs: float) -> bool:
    return stepcounter % (desiredstepsizeInMs / (SIMULATION_DT_IN_SEC * 1000)) == 0 


def init_motor(sim, object_id: int, init_velocity: float = 0.0) -> None:
    sim.setObjectInt32Param(object_id, sim.jointintparam_dynctrlmode, sim.jointdynctrl_velocity)
    set_motor_target_velocity(sim, object_id, velocity=init_velocity)

def set_motor_target_velocity(sim, object_id: int, velocity: float) -> None:
    sim.setJointTargetVelocity(object_id, velocity)

# ============================================================================
# TURTLEBOT CLASS
# ============================================================================

class Turtlebot:
    def __init__(self, client: RemoteAPIClient, sim):
        self.prevTime = 0.0

        self.client = client
        self.sim = sim
        self.body = sim.getObject("/turtlebot")
        self.gear_l = sim.getObject("/turtlebot_left_wheel_joint")
        self.gear_r = sim.getObject("/turtlebot_right_wheel_joint")
        self.forceSensor = sim.getObject("/ForceSensor")
        self.otherSensors = []
        self.otherSensors.append(sim.getObject(f"/SensorFrontRight"))
        self.otherSensors.append(sim.getObject(f"/SensorBackRight"))
        self.otherSensors.append(sim.getObject(f"/SensorBackLeft"))
        self.otherSensors.append(sim.getObject(f"/SensorFrontLeft"))
        # self.imu = sim.getObject("/turtlebot_imu_link_visual")
        self.wheelRadiusInM = 0.066/2
        self.wheelDistanceInM = 0.160

        sim.setObjectInt32Param(self.gear_l, sim.jointintparam_dynctrlmode, sim.jointdynctrl_velocity)
        sim.setObjectInt32Param(self.gear_r, sim.jointintparam_dynctrlmode, sim.jointdynctrl_velocity)
        sim.setJointMaxForce(self.gear_l, 200.0)
        sim.setJointMaxForce(self.gear_r, 200.0)
        sim.setJointTargetVelocity(self.gear_l, 0.0)
        sim.setJointTargetVelocity(self.gear_r, 0.0)

        self.sensorValues: List[float] = [-1] * 360
        self.LidarSensorDefault:float = -1
        self.LidarSensorMaxInM:float = 3.500
        self.LidarSensorMinInM:float = 0.120
        self.otherSensorValues: List[float] = [-1] * 4

        self.motorVelLeftRadSec:float = 0.0
        self.motorVelRightRadSec:float = 0.0
        self.motorVelMaxInRadSec:float = 2*math.pi  * 10
        self.translationalSpeedInMSec:float = 0.0
        self.rotationalSpeedInRadSec:float = 0.0
        self.maxTranslationalSpeedInMSec:float = 1
        self.maxRotationalSpeedInRadSec:float = 2*math.pi

        self.imuLinAccelerationInMSec2:List[float] = [0.0,0.0,0.0] # (PIPAs,Xa,Ya,Za)
        self.imuGyroInRadSec:List[float] = [0.0,0.0,0.0] # (IRIGs,Xg,Yg,Zg)
    
        self.prevVel: List[float] = [0.0,0.0,0.0]
        self.prevOri: List[float] = [0.0,0.0,0.0]
        self.prevPos: List[float] = [0.0,0.0,0.0] 

        #UNUSED FOR NOW
        self.distanceMoved:List[float] = [0.0,0.0,0.0]
        self.rotationMoved:List[float] = [0.0,0.0,0.0]
        
        self.prevPos: List[float] = [0.0,0.0,0.0]
    
    def updateOtherDistanceSensor(self, sensorid, id):
        if self.sim.readProximitySensor(sensorid)[0]:
            self.otherSensorValues[id] = self.sim.readProximitySensor(sensorid)[1]
        else:
            self.otherSensorValues[id] = -1
    
    def updateSensorValues(self, time):
        # imu
        dt = time - self.prevTime
        self.prevTime = time
        vel = self.sim.getObjectVelocity(self.body)[0]

        # mass = 0.825735  # mass turtlebot in Kg
        # force = self.sim.readForceSensor(self.forceSensor)[1]
        # self.imuLinAccelerationInMSec2 = [force[0] / mass, force[1] / mass, force[2] / mass]

        ori = self.sim.getObjectOrientation(self.body)
        self.prevPos = self.sim.getObjectPosition(self.body)
        if dt > 0:
            self.imuGyroInRadSec = [(ori[i] - self.prevOri[i]) / dt for i in range(3)]
            self.imuLinAccelerationInMSec2 = [(vel[i] - self.prevVel[i]) / dt for i in range(3)]
        self.prevVel = vel
        self.prevOri = ori

        # motorencoders
        self.motorVelLeftRadSec = self.sim.getJointTargetVelocity(self.gear_l)
        self.motorVelRightRadSec = self.sim.getJointTargetVelocity(self.gear_r)
    
    def setMotorSpeedLeft(self, speedInRadSec: float):
        self.sim.setJointTargetVelocity(self.gear_l, speedInRadSec)
    def setMotorSpeedRight(self, speedInRadSec: float):
        self.sim.setJointTargetVelocity(self.gear_r, speedInRadSec)
    def setMotorSpeeds(self, speedLeftInRadSec: float, speedRightInRadSec: float):
        self.sim.setJointTargetVelocity(self.gear_l, speedLeftInRadSec)
        self.sim.setJointTargetVelocity(self.gear_r, speedRightInRadSec)
        
    def setTranslationalAndRotationalSpeed(self, translationalSpeedInMSec: float, rotationalSpeedInRadSec: float):
        # positive rotationalSpeed is turning right and negative rotationalSpeed is turning left
        if (translationalSpeedInMSec > self.maxTranslationalSpeedInMSec or translationalSpeedInMSec < -self.maxTranslationalSpeedInMSec):
            translationalSpeedInMSec = max(-self.maxTranslationalSpeedInMSec, min(translationalSpeedInMSec,  self.maxTranslationalSpeedInMSec))
            print("ERROR: desired translational speed is out of bounds!")
        if (rotationalSpeedInRadSec > self.maxRotationalSpeedInRadSec or rotationalSpeedInRadSec < -self.maxRotationalSpeedInRadSec):
            rotationalSpeedInRadSec = max(-self.maxRotationalSpeedInRadSec, min(rotationalSpeedInRadSec,  self.maxRotationalSpeedInRadSec))
            print("ERROR: desired rotational speed is out of bounds!")
        
        rotationalWheelVelocityLeftInRadSec = (translationalSpeedInMSec + ((self.wheelDistanceInM/2)*rotationalSpeedInRadSec))/self.wheelRadiusInM
        rotationalWheelVelocityRightInRadSec = (translationalSpeedInMSec - ((self.wheelDistanceInM/2)*rotationalSpeedInRadSec))/self.wheelRadiusInM
        
        if (rotationalWheelVelocityLeftInRadSec > self.motorVelMaxInRadSec): 
            rotationalWheelVelocityLeftInRadSec = self.motorVelMaxInRadSec
            print("ERROR: desired translational + rotational speed makes the rotational Left wheel velocities too high!")
        if (rotationalWheelVelocityLeftInRadSec < -self.motorVelMaxInRadSec):
            rotationalWheelVelocityLeftInRadSec = -self.motorVelMaxInRadSec
            print("ERROR: desired translational + rotational speed makes the rotational Left wheel velocities too neg high!")
        if (rotationalWheelVelocityRightInRadSec > self.motorVelMaxInRadSec): 
            rotationalWheelVelocityRightInRadSec = self.motorVelMaxInRadSec
            print("ERROR: desired translational + rotational speed makes the rotational Right wheel velocities too high!")
        if (rotationalWheelVelocityRightInRadSec < -self.motorVelMaxInRadSec):
            rotationalWheelVelocityRightInRadSec = -self.motorVelMaxInRadSec
            print("ERROR: desired translational + rotational speed makes the rotational Right wheel velocities too neg high!")
        
        
        self.sim.setJointTargetVelocity(self.gear_l, rotationalWheelVelocityLeftInRadSec)
        self.sim.setJointTargetVelocity(self.gear_r, rotationalWheelVelocityRightInRadSec)

    def getTranslationalInMSecAndRotationalSpeedInRadSec(self) -> list[float]:
        rotationalWheelVelocityLeftInRadSec = self.motorVelLeftRadSec
        rotationalWheelVelocityRightInRadSec = self.motorVelRightRadSec
        # theta = (-self.wheelRadiusInM/self.wheelDistanceInM) * rotationalWheelVelocityLeftInRadSec + (self.wheelRadiusInM/self.wheelDistanceInM) * rotationalWheelVelocityRightInRadSec
        # v_x = (self.wheelRadiusInM*rotationalWheelVelocityLeftInRadSec)/2 * math.cos(theta) + (self.wheelRadiusInM*rotationalWheelVelocityRightInRadSec)/2 * math.cos(theta)
        # v_y = (self.wheelRadiusInM*rotationalWheelVelocityLeftInRadSec)/2 * math.sin(theta) + (self.wheelRadiusInM*rotationalWheelVelocityRightInRadSec)/2 * math.sin(theta)
        # v_tot = math.sqrt(v_x*v_x + v_y*v_y)
        v_r = rotationalWheelVelocityRightInRadSec * self.wheelRadiusInM
        v_l = rotationalWheelVelocityLeftInRadSec * self.wheelRadiusInM
        v_b = (v_r + v_l)/2
        w = -1*(v_r - v_l)/self.wheelDistanceInM # Positive is turn right, negative is turn left
        if w == 0 :
            turnRadius = 0
        else:
            turnRadius = v_b / w
        return [v_b,w,turnRadius]


    def __str__(self) -> str:
        # Adjust to print what you want
        return (f"Robot Status: left={self.motorVelLeftRadSec}rad/s, right={self.motorVelRightRadSec}rad/s, tra={self.translationalSpeedInMSec}, rot={self.rotationalSpeedInRadSec}, sensor={self.sensorValues}")
    
    def toJson(self) -> str:
        data = {
            "sensorValues": self.sensorValues,
            "imuAcceleration": self.imuLinAccelerationInMSec2,
            "imuGyro": self.imuGyroInRadSec,
            "sensorDefault": self.LidarSensorDefault,
            "lidarSensorMaxInM": self.LidarSensorMaxInM,
            "motorVelMaxInRadSec": self.motorVelMaxInRadSec,
            "motorVelLeftRadSec": self.motorVelLeftRadSec,
            "motorVelRightRadSec": self.motorVelRightRadSec,
            "maxTranslationalSpeedInMSec": self.maxTranslationalSpeedInMSec,
            "translationalSpeedInMSec": self.translationalSpeedInMSec,
            "maxRotationalSpeedInRadSec": self.maxRotationalSpeedInRadSec,
            "rotationalSpeedInRadSec": self.rotationalSpeedInRadSec,
            "wheelDistanceInM": self.wheelDistanceInM,
            "wheelRadiusInM": self.wheelRadiusInM,
            "position": self.prevPos,
            "orientation": self.prevOri,
            "otherSensorValues": self.otherSensorValues
        }
        return data

    def toJsonString(self) -> str:
        return json.dumps(self.toJson())

# ============================================================================
# MAIN APPLICATION LOGIC (from main.py)
# ============================================================================

def get_motor_values(json_string):
    try:
        data = json.loads(json_string)
        motor_left = data["outputData"]["turtlebot"]["motorLeft"]
        motor_right = data["outputData"]["turtlebot"]["motorRight"]
        
        return {
            "leftVel": motor_left,
            "rightVel": motor_right
        }
        
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        print(f"Error parsing JSON or accessing motor values: {e}")
        return None



# Information from Haskell controller
wheelVels =  {}
wheelVels["errFlag"] = False
wheelVels["debugMsg"] = '"No Error"'
wheelVels["leftVel"] = 0.0
wheelVels["rightVel"] = 0.0
wheelVels["other"] = 0

start_time = None

# Inter-process communication using file flag
SHUTDOWN_FLAG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "stop.flag")

def check_shutdown_flag():
    """Check if shutdown flag file exists"""
    return os.path.exists(SHUTDOWN_FLAG)

# The callback for when a PUBLISH message is received from the server.
def on_message(client, userdata, msg):
    global wheelVels 
    json_string = msg.payload.decode()  # Decode the payload to get the message as a string
    try:
        data = json.loads(json_string)
        
        # Extract motor values
        motor_left = data["outputData"]["turtlebot"]["motorLeft"]
        motor_right = data["outputData"]["turtlebot"]["motorRight"]
        
        # Extract debug information
        debug_msg = data.get("debugString", "No debug message")
        error_flag = data.get("errorFlag", False)
        
        wheelVels["leftVel"] = float(motor_left)
        wheelVels["rightVel"] = float(motor_right)
        wheelVels["errFlag"] = error_flag
        wheelVels["debugMsg"] = debug_msg
        
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        print(f"Parsing error: {e}")
        wheelVels["errFlag"] = True
        wheelVels["debugMsg"] = f"Parsing error: {e}"   

# Function to handle subscription in a separate thread
def subscribe_to_topic():
    subscriber_client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    subscriber_client.username_pw_set(MQTT_USER, MQTT_PWD)
    subscriber_client.on_message = on_message

    # Connect to the broker
    subscriber_client.connect(MQTT_BROKER, MQTT_PORT, keepalive=60)
    subscriber_client.subscribe(TO_SIM_TOPIC)

    # Start the loop (blocking inside this thread)
    subscriber_client.loop_forever()

if __name__ ==  "__main__":
    parser = argparse.ArgumentParser(description="FURBO CoppeliaSim simulation script")
    parser.add_argument("--max-time", type=float, default=10.0,
                        help="Maximum simulation time in seconds (default: 10)")
    args = parser.parse_args()
    MAX_SIM_TIME = args.max_time
    print(f"[Simulation] Max time: {MAX_SIM_TIME}s")

    # Setting up connection and starting simulation
    try:
        client = RemoteAPIClient()
        sim = client.require('sim')
        sim_step = 0.05  # 50 ms
        sim.setFloatParam(sim.floatparam_simulation_time_step, sim_step)
        sim.setStepping(True)
        sim.startSimulation()

        # Setup phase (formerly in setup function)
        # Create an mqtt client instance
        mqtt_client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
        mqtt_client.username_pw_set(MQTT_USER, MQTT_PWD)
        # Connect to the mqtt broker
        mqtt_client.connect(MQTT_BROKER, MQTT_PORT, 60)
        mqtt_client.loop_start()

        # Start thread to monitor mqtt topic fsm/desiredstate
        subscriber_thread = threading.Thread(target=subscribe_to_topic)
        subscriber_thread.daemon = True  # Ensure it stops when the main program exits
        subscriber_thread.start()

        # Initialize robot and other components
        turtlebot = Turtlebot(client, sim)

        start_time = time.time()
        
        # Starting the main simulation loop
        stepcounter: int = 0
        sim_time = sim.getSimulationTime()
        sim_realtime = True
        stop_sim = False
        
        while sim_time < MAX_SIM_TIME:
            iter_start = time.perf_counter()
            stepcounter = stepcounter+1
            if(get_time_step_in_ms(stepcounter, 50)): # Adjust steptime

                # Main program logic (formerly in main function)
                timediff = time.time() - start_time
                
                # 1. updating sensors (if needed)
                # turtlebot.updateSensorValues(sim.getSimulationTime())

                # 2. Send data to Haskell controller
                data = {}
                data["turtlebot"] = turtlebot.toJson()
                final_json_string = json.dumps(data)
                testje = {
                    "turtlebot": {
                        "sensorFrontOne": sim.readProximitySensor(sim.getObject("/SensorFrontOne"))[1],
                        "sensorFrontTwo": sim.readProximitySensor(sim.getObject("/SensorFrontTwo"))[1],
                        "sensorBackRight": sim.readProximitySensor(sim.getObject("/SensorBackRight"))[1],
                        "sensorFrontRight": sim.readProximitySensor(sim.getObject("/SensorFrontRight"))[1],
                        "sensorBackLeft": sim.readProximitySensor(sim.getObject("/SensorBackLeft"))[1],
                        "sensorFrontLeft": sim.readProximitySensor(sim.getObject("/SensorFrontLeft"))[1],
                        "sensorFrontOneDetect": sim.readProximitySensor(sim.getObject("/SensorFrontOne"))[0],
                        "sensorFrontTwoDetect": sim.readProximitySensor(sim.getObject("/SensorFrontTwo"))[0],
                        "sensorBackRightDetect": sim.readProximitySensor(sim.getObject("/SensorBackRight"))[0],
                        "sensorFrontRightDetect": sim.readProximitySensor(sim.getObject("/SensorFrontRight"))[0],
                        "sensorBackLeftDetect": sim.readProximitySensor(sim.getObject("/SensorBackLeft"))[0],
                        "sensorFrontLeftDetect": sim.readProximitySensor(sim.getObject("/SensorFrontLeft"))[0],
                        "xCoor": sim.getObjectPosition(sim.getObject("/turtlebot"))[0],
                        "yCoor": sim.getObjectPosition(sim.getObject("/turtlebot"))[1],
                        "zRot": sim.getObjectOrientation(sim.getObject("/turtlebot"))[2],
                    }
                }
                # print(sim.getObjectPosition(sim.getObject("/turtlebot"))[0])

                mqtt_client.publish(FROM_SIM_TOPIC, json.dumps(testje), qos=0, retain=False)

                mqtt_client.publish("furbo/input/target", json.dumps({"target": {
                        "xCoorTarget": sim.getObjectPosition(sim.getObject("/Target"))[0],
                        "yCoorTarget": sim.getObjectPosition(sim.getObject("/Target"))[1],
                        "width": 0.20,
                    }}), qos=0, retain=False)

                # Publish simulation time last so it acts as the sense trigger
                mqtt_client.publish(SIM_TIME_TOPIC, json.dumps({"simulationTime": sim.getSimulationTime() * 1000}), qos=0, retain=False)

                # 3. actuating robot based on received messages from Haskell controller
                if not wheelVels["errFlag"]:
                    turtlebot.setMotorSpeeds(wheelVels["leftVel"], wheelVels["rightVel"])
                    # turtlebot.setMotorSpeeds(10, 10)
                else:
                    turtlebot.setMotorSpeeds(0, 0)  # Stop motors if there's an error

                # 4. printing some values
                wheelVels["debugMsg"] = wheelVels["debugMsg"]
                posFromSim = list(round(x, 3) for x in sim.getObjectPosition(turtlebot.body))
                posFromSim[0] = round(posFromSim[0]+1.3, 3)
                orFromSim = list(round(x, 3) for x in sim.getObjectOrientation(turtlebot.body))
                def round_zero(x):
                    r = round(x, 2)
                    return 0.0 if r == -0.0 else r
                    
                # 5. set simulation parameters
                if(('STOPSIM' in wheelVels["debugMsg"]) or check_shutdown_flag()):
                    stop_sim = True
                    # Clean up shutdown flag file if it exists
                    if os.path.exists(SHUTDOWN_FLAG):
                        try:
                            os.remove(SHUTDOWN_FLAG)
                            print("Shutdown flag file removed.")
                        except OSError as e:
                            print(f"Error removing shutdown flag file: {e}")
                
                if stop_sim:
                    break

            # Advance simulation by one step.
            # In non-realtime mode: call immediately (no sleep — stepping mode gates naturally).
            # In realtime mode: pace to the sim_step interval using perf_counter so that
            # Windows timer inaccuracy does not affect the update rate.
            sim.step()
            if sim_realtime:
                deadline = iter_start + sim_step
                remaining = deadline - time.perf_counter()
                if remaining > 0.002:          # sleep for most of the interval
                    time.sleep(remaining - 0.002)
                while time.perf_counter() < deadline:  # busy-spin for the last 2 ms
                    pass

            sim_time = sim.getSimulationTime()
            
    # Stop simulation gracefully if an error occurs
    except Exception as error:
        print(f'An exception occurred in "test.py": {error} \n {traceback.format_exc()}') 
        sim.stopSimulation()
    except KeyboardInterrupt as ki:
        print(f'KeyboardInterrupt: Stopping simulation gracefully!')
        sim.stopSimulation()
    else: 
        sim.stopSimulation()